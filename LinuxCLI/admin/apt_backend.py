"""APT operations for the separately installed administrator helper."""

from contextlib import ExitStack, contextmanager
import hashlib
import json
import os
from pathlib import Path
import re

import apt
import apt_pkg


@contextmanager
def _package_permissions():
    # APT hooks should create files with the usual system permissions.
    # Restore the helper's private mask before updating the request journal.
    previous = os.umask(0o022)
    try:
        yield
    finally:
        os.umask(previous)


def _repositories(sources):
    # Keep URI credentials, internal paths and repository options out of history.
    result = []
    for index, source in enumerate(sources.list, 1):
        label = f"APT #{index}"
        if re.fullmatch(r"[a-zA-Z0-9][a-zA-Z0-9.+_~-]{0,63}", source.dist):
            label += f" ({source.dist})"
        result.append(label)
    if not result:
        raise RuntimeError("unavailable")
    return result


def _state(sources, archives):
    # Include source options (e.g. Signed-By) even when the display labels,
    # selected versions and repository URIs stay the same.
    config = apt_pkg.config
    files = [Path(config.find_file("Dir::Etc::sourcelist")),
             Path(config.find_file("Dir::Etc::main"))]
    files += sorted(Path(config.find_dir("Dir::Etc::parts")).glob("*"))
    parts = Path(config.find_dir("Dir::Etc::sourceparts"))
    files += sorted(p for p in parts.glob("*") if p.suffix in (".list", ".sources"))
    if archives:
        files += [Path(config.find_file(k)) for k in (
            "Dir::State::status", "Dir::State::extended_states", "Dir::Etc::preferences"
        )]
        files += sorted(Path(config.find_dir("Dir::Etc::preferencesparts")).glob("*"))
    state = [
        apt_pkg.VERSION,
        [(s.uri, s.dist, s.is_trusted) for s in sources.list],
        [(str(p), hashlib.sha256(p.read_bytes()).hexdigest()) for p in files if p.is_file()],
        archives,
    ]
    return hashlib.sha256(json.dumps(state, sort_keys=True).encode()).hexdigest()


def _installed():
    # Use dpkg's actual architecture (including "all") and require configured
    # packages. A half-completed install with the requested version isn't success.
    result = {}
    with open(apt_pkg.config.find_file("Dir::State::status"), "rb") as status:
        for row in apt_pkg.TagFile(status):
            _, error, state = row["Status"].split()
            if error != "ok" or state not in ("installed", "config-files", "not-installed"):
                raise RuntimeError("conflict")
            if state == "installed":
                result[row["Package"], row["Architecture"]] = row["Version"]
    return result


def _solve(cache, targets):
    if cache.broken_count or cache.dpkg_journal_dirty:
        raise RuntimeError("conflict")
    resolver = apt.cache.ProblemResolver(cache)
    with cache.actiongroup():
        for t in targets:
            package = cache.get(f"{t['name']}:{t['arch']}")
            if (not package or not package.installed or not package.candidate
                    or package.installed.architecture != t["arch"]
                    or package.installed.version != t["current"]
                    or package.candidate.version != t["target"]):
                raise RuntimeError("changed")
            if package._pkg.selected_state == apt_pkg.SELSTATE_HOLD or not package.is_upgradable:
                raise RuntimeError("conflict")
            resolver.protect(package)
            automatic = package.is_auto_installed
            package.mark_install(auto_fix=False)
            package.mark_auto(automatic)
    if cache.broken_count:
        resolver.resolve()
    if cache.broken_count:
        raise RuntimeError("conflict")

    changes, archives = [], []
    for package in sorted(cache.get_changes(), key=lambda p: p.fullname):
        before = package.installed
        after = None if package.marked_delete else package.candidate
        if package._pkg.selected_state == apt_pkg.SELSTATE_HOLD:
            raise RuntimeError("conflict")
        if after is None:
            if (not before or package.essential
                    or before.record.get("Protected", "").lower() == "yes"):
                raise RuntimeError("conflict")
        else:
            if before and (before.architecture != after.architecture
                           or apt_pkg.version_compare(after.version, before.version) <= 0):
                raise RuntimeError("conflict")
            if getattr(package, "phasing_applied", False):
                raise RuntimeError("conflict")
            if not after.sha256 or not any(origin.trusted for origin in after.origins):
                raise RuntimeError("unavailable")
            archives.append((package.fullname, after.sha256, after.uris))
        changes.append({
            "name": package.shortname,
            "arch": (after or before).architecture,
            "current": before.version if before else "",
            "target": after.version if after else "",
        })
    if any(t not in changes for t in targets):
        raise RuntimeError("conflict")
    return changes, archives


def _upgrade(targets, authorize, execute):
    expected = _installed()
    with apt.Cache(memonly=True) as cache:
        try:
            changes, archives = _solve(cache, targets)
        except apt_pkg.Error as exc:
            raise RuntimeError("conflict") from exc
        sources = cache._list
        state = _state(sources, archives)
        if not authorize(_repositories(sources), changes, state) or not execute:
            return
        if state != _state(sources, archives):
            raise RuntimeError("changed")
        for change in changes:
            key = change["name"], change["arch"]
            if change["target"]:
                expected[key] = change["target"]
            else:
                del expected[key]

        class ConfirmedInstall(apt.progress.base.InstallProgress):
            def start_update(self):
                # Fetching archives may take minutes. APT still holds the
                # frontend lock here and has not started dpkg.
                if state != _state(sources, archives):
                    raise RuntimeError("changed")

        try:
            # Keep the frontend lock and commit the exact dependency cache we
            # previewed. No second solver and no package-spec interpretation.
            with _package_permissions():
                if not cache.commit(install_progress=ConfirmedInstall(), allow_unauthenticated=False):
                    raise RuntimeError("partial")
            if _installed() != expected:
                raise RuntimeError("partial")
        except apt.cache.LockFailedException as exc:
            raise RuntimeError("busy") from exc
        except (apt.cache.FetchFailedException, apt.cache.UntrustedException) as exc:
            raise RuntimeError("unavailable") from exc
        except (SystemError, OSError, RuntimeError) as exc:
            raise RuntimeError("partial") from exc


def _refresh(authorize, execute):
    sources = apt_pkg.SourceList()
    sources.read_main_list()
    state = _state(sources, [])
    if not authorize(_repositories(sources), [], state) or not execute:
        return
    if state != _state(sources, []):
        raise RuntimeError("changed")
    status = Path(apt_pkg.config.find_file("Dir::State::status"))
    before = hashlib.sha256(status.read_bytes()).digest()
    # The default permits old cached lists to hide a failed repository.
    apt_pkg.config.set("APT::Update::Error-Mode", "any")
    try:
        with _package_permissions():
            if not apt_pkg.Cache(None).update(apt.progress.base.AcquireProgress(), sources):
                raise RuntimeError("partial")
    except apt_pkg.Error as exc:
        raise RuntimeError("partial") from exc
    if before != hashlib.sha256(status.read_bytes()).digest():
        raise RuntimeError("partial")


def run(targets, authorize, *, execute=False):
    if (apt_pkg.version_compare(apt_pkg.VERSION, "2.4") < 0
            or apt_pkg.config.find_b("Debug::NoLocking")):
        raise RuntimeError("unsupported")
    apt_pkg.config.set("Dir::Cache::pkgcache", "")
    apt_pkg.config.set("Dir::Cache::srcpkgcache", "")
    with ExitStack() as stack:
        if execute:
            lists = Path(apt_pkg.config.find_dir("Dir::State::lists"))
            try:
                stack.enter_context(apt_pkg.SystemLock())
                stack.enter_context(apt_pkg.FileLock(str(lists / "lock")))
                if targets:
                    archives = Path(apt_pkg.config.find_dir("Dir::Cache::archives"))
                    stack.enter_context(apt_pkg.FileLock(str(archives / "lock")))
            except apt_pkg.Error as exc:
                raise RuntimeError("busy") from exc
        if targets:
            _upgrade(targets, authorize, execute)
        else:
            _refresh(authorize, execute)
