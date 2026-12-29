"""Fedora DNF5 operations for the administrator-installed helper."""

from contextlib import ExitStack
import fcntl
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import tempfile

import libdnf5 as dnf

RPM = Path("/usr/lib/sysimage/rpm")
STATE = Path("/usr/lib/sysimage/libdnf5")


def _copy_state(root):
    # Opening the live RPM SQLite database can change its WAL and SHM even
    # during a query. Solve previews in a private installroot instead.
    for directory, patterns in ((RPM, ("rpmdb.sqlite", "rpmdb.sqlite-wal")), (STATE, ("*.toml",))):
        destination = root / directory.relative_to("/")
        destination.mkdir(parents=True)
        for pattern in patterns:
            for path in directory.glob(pattern):
                shutil.copy2(path, destination / path.name)


def _installed(root):
    output = subprocess.check_output(
        ["/usr/bin/rpm", "--root", str(root), "-qa", "--qf", r"%{name}\t%{arch}\t%{evr}\n"],
        text=True, stderr=subprocess.DEVNULL)
    packages = output.splitlines()
    if not packages or len(packages) != len(set(packages)):
        raise RuntimeError("unsupported")
    return {tuple(line.split("\t")) for line in packages}


def _lock(base, stack):
    if hasattr(base, "lock_system_repo"):
        if not base.lock_system_repo(dnf.utils.LockAccess_WRITE, dnf.utils.LockBlocking_NON_BLOCKING):
            raise RuntimeError("busy")
    else:
        # Fedora 43's libdnf5 only takes this POSIX process lock inside run().
        # Acquire it before solving too. libdnf5 re-acquires it in this process.
        path = Path("/run/dnf/rpmtransaction.lock")
        path.parent.mkdir(exist_ok=True)
        lock = stack.enter_context(path.open("a"))
        try:
            fcntl.lockf(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            raise RuntimeError("busy") from None


def _repositories(base, root, upgrade):
    sack = base.get_repo_sack()
    sack.create_repos_from_system_configuration()
    query = dnf.repo.RepoQuery(base)
    query.filter_enabled(True)
    repos = sorted(query, key=lambda r: r.get_id())
    if not repos:
        raise RuntimeError("unavailable")
    for repo in repos:
        if not re.fullmatch(r"[A-Za-z0-9_.:-]{1,256}", repo.get_id()):
            raise RuntimeError("unsupported")
        config = repo.get_config()
        config.skip_if_unavailable = False
        config.build_cache = False
        if upgrade and root != Path("/"):
            cache = Path(repo.get_cachedir())
            live = Path("/") / cache.relative_to(root)
            if (live / "attrs/expired").exists():
                raise RuntimeError("unavailable")
            shutil.copytree(live / "repodata", cache / "repodata")
    if upgrade:
        sack.load_repos()
        if any(repo.is_expired() for repo in repos):
            raise RuntimeError("unavailable")
    return repos


def _inputs(base, repos, upgrade):
    # Do not send URLs (which can include credentials), local paths or
    # repository configuration to the client. Bind the resolved origins and
    # the selected metadata generation to the confirmation.
    config = base.get_config()
    files = {Path(config.config_file_path), Path("/etc/dnf/versionlock.toml")}
    for directory in (*config.reposdir, *config.varsdir, "/etc/dnf/repos.override.d",
                      "/etc/dnf/libdnf5.conf.d", "/usr/share/dnf5/repos.override.d"):
        files.update(p for p in Path(directory).glob("*") if p.is_file())
    sources = []
    for repo in repos:
        options = repo.get_config()
        values = []
        for name in ("baseurl", "metalink", "mirrorlist", "gpgkey", "pkg_gpgcheck", "repo_gpgcheck"):
            option = getattr(options, "get_" + name + "_option")()
            values.append(None if option.empty() else option.get_value_string())
        if upgrade:
            index = Path(repo.get_cachedir()) / "repodata/repomd.xml"
            values.append(hashlib.sha256(index.read_bytes()).hexdigest())
        sources.append((repo.get_id(), values))
    digest = hashlib.sha256(json.dumps(sources).encode())
    for path in sorted(files):
        if path.is_file():
            digest.update(os.fsencode(path) + b"\0" + hashlib.sha256(path.read_bytes()).digest())
    return digest.hexdigest()


def _resolve(base, targets, installed):
    goal = dnf.base.Goal(base)
    for row in targets:
        if (row["name"], row["arch"], row["current"]) not in installed:
            raise RuntimeError("changed")
        # Never interpret user strings as DNF specs, globs or providers.
        candidates = dnf.rpm.PackageQuery(base)
        candidates.filter_name(row["name"])
        candidates.filter_arch(row["arch"])
        candidates.filter_upgrades()
        candidates.filter_versionlock()
        candidates.filter_latest_evr()
        candidates.filter_evr(row["target"])
        if candidates.empty():
            raise RuntimeError("conflict")
        goal.add_rpm_upgrade(candidates)

    transaction = goal.resolve()
    if transaction.get_problems() != dnf.base.GoalProblem_NO_PROBLEM:
        raise RuntimeError("conflict")
    changes, artifacts = {}, []
    expected = installed.copy()
    for item in transaction.get_transaction_packages():
        pkg = item.get_package()
        name, arch, evr = pkg.get_name(), pkg.get_arch(), pkg.get_evr()
        key = (name, arch)
        row = changes.setdefault(key, dict(name=name, arch=arch, current="", target=""))
        action = item.get_action()
        if action in (dnf.transaction.TransactionItemAction_INSTALL, dnf.transaction.TransactionItemAction_UPGRADE):
            if row["target"] or not pkg.is_pkg_gpgcheck_enabled():
                raise RuntimeError("unsupported")
            row["target"] = evr
            artifacts.append((pkg.get_nevra(), pkg.get_repo_id(), pkg.get_checksum().get_checksum(), item.get_reason()))
            expected.add((name, arch, evr))
        elif action in (dnf.transaction.TransactionItemAction_REPLACED, dnf.transaction.TransactionItemAction_REMOVE):
            if row["current"] or (name, arch, evr) not in installed:
                raise RuntimeError("unsupported")
            row["current"] = evr
            expected.remove((name, arch, evr))
        else:
            # No downgrades, reinstalls or implicit reason changes.
            raise RuntimeError("unsupported")

    rows = [changes[key] for key in sorted(changes)]
    if any(row not in rows for row in targets):
        raise RuntimeError("conflict")
    return transaction, rows, sorted(artifacts), expected


class _Errors(dnf.rpm.TransactionCallbacks):
    failed = False

    def script_error(self, *args):
        self.failed = True

    unpack_error = cpio_error = script_error


def _run(targets, authorize, execute, stack):
    root = Path("/")
    if not execute:
        root = Path(stack.enter_context(tempfile.TemporaryDirectory()))
        _copy_state(root)
    base = dnf.base.Base()
    config = base.get_config()
    config.installroot = str(root)
    config.use_host_config = True
    base.load_config()
    config.plugins = False
    config.assumeyes = False
    config.assumeno = True
    config.allow_downgrade = False
    config.cacheonly = "metadata" if targets else "none"
    if config.system_state_dir != str(STATE) or config.installroot != str(root):
        raise RuntimeError("unsupported")
    if execute:
        _lock(base, stack)
    else:
        # With use_host_config, auto-detecting releasever would still open
        # the live RPM database. Detect it from our copy and preserve varsdir
        # overrides, which libdnf5 loads at the same priority during setup.
        variables = base.get_vars()
        release = variables.detect_release(base.get_weak_ptr(), str(root))
        if not release:
            raise RuntimeError("unsupported")
        variables.set("releasever", release.__deref__(), dnf.conf.Vars.Priority_VARSDIR)
    base.setup()
    installed = _installed(root)
    repos = _repositories(base, root, bool(targets))
    inputs = _inputs(base, repos, bool(targets))
    rows, artifacts, expected = [], [], installed
    if targets:
        transaction, rows, artifacts, expected = _resolve(base, targets, installed)
    state = hashlib.sha256(json.dumps([inputs, sorted(installed), artifacts]).encode()).hexdigest()
    if not authorize([r.get_id() for r in repos], rows, state) or not execute:
        return

    # Leave DNF metadata readable by ordinary SSH accounts, as with dnf5.
    previous = os.umask(0o022)
    stack.callback(os.umask, previous)
    if targets:
        transaction.download()
    if inputs != _inputs(base, repos, bool(targets)) or installed != _installed(root):
        raise RuntimeError("changed")
    if targets:
        errors = _Errors()
        transaction.set_callbacks(dnf.rpm.TransactionCallbacksUniquePtr(errors))
        transaction.set_description("Duo package upgrade")
        result = transaction.run()
        if result != dnf.base.Transaction.TransactionRunResult_SUCCESS or errors.failed:
            raise RuntimeError("partial")
    else:
        for repo in repos:
            repo.expire()
        base.get_repo_sack().load_repos(dnf.repo.Repo.Type_AVAILABLE)
        if any(repo.is_expired() for repo in repos):
            raise RuntimeError("partial")
    if _installed(root) != expected:
        raise RuntimeError("partial")


def run(targets, authorize, *, execute=False):
    try:
        with ExitStack() as stack:
            _run(targets, authorize, execute, stack)
    except (dnf.exception.Error, OSError, subprocess.CalledProcessError) as exc:
        raise RuntimeError("unavailable") from exc
