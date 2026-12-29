#!/usr/bin/env python3
"""Exercise the installed helper against real signed test RPMs in disposable Fedora."""

import argparse
import fcntl
from hashlib import sha256
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import uuid

ADMIN = Path("/usr/local/libexec/duo-packages")
REPO = Path("/var/tmp/duo-dnf-repo")
SOURCE = Path("/etc/yum.repos.d/duo.repo")
CACHE = Path("/var/cache/libdnf5")
ACCOUNT = "duotest"
SUDO = ["sudo", "-n", "-k", str(ADMIN / "operate"), "dnf5"]


def command(*args, **kwargs):
    return subprocess.check_output(args, text=True, **kwargs)


def build(directory, version, packages):
    spec = f"""Name: duo-test
Version: {version}
Release: 1
Summary: Duo fixture
License: MIT
BuildArch: noarch
%description
Duo package operation fixture
"""
    for name, options in packages.items():
        spec += f"""
%package -n duo-{name}
Summary: Duo fixture
{options}
%description -n duo-{name}
Duo package operation fixture
%files -n duo-{name}
"""
    path = directory / "test.spec"
    path.write_text(spec)
    command("rpmbuild", "--quiet", "--define", f"_topdir {directory}", "-bb", str(path))
    return sorted((directory / "RPMS/noarch").glob(f"duo-*-{version}-1.noarch.rpm"))


def seed():
    # No public keys from the test or private package sources enter the host.
    REPO.mkdir()
    with Path("/etc/dnf/dnf.conf").open("a") as config:
        config.write("\nreposdir=/etc/yum.repos.d\n")
    for source in SOURCE.parent.glob("*.repo"):
        source.unlink()
    SOURCE.write_text(f"""[duo]
name=Duo fixture
baseurl=file://{REPO}
enabled=1
gpgcheck=1
excludepkgs=duo-held
[disabled]
name=Offline
baseurl=file:///does-not-exist
enabled=0
""")
    upgrades = {
        "first": "Requires: duo-shared",
        "second": "Requires: duo-shared",
        "shared": "",
        "held": "",
        "dependent": "Requires: duo-held >= 2",
        "replace": "Obsoletes: duo-obsolete < 2",
        "conflict": "Conflicts: duo-second >= 2",
        "broken": "%post -n duo-broken\nexit 1",
    }
    original = {key: "" for key in upgrades if key != "shared"}
    original["obsolete"] = ""
    with tempfile.TemporaryDirectory() as scratch:
        directory = Path(scratch)
        os.environ["GNUPGHOME"] = str(directory / "gpg")
        Path(os.environ["GNUPGHOME"]).mkdir(mode=0o700)
        command("gpg", "--batch", "--passphrase", "", "--quick-generate-key",
                "Duo DNF fixture <fixture@example.invalid>", "ed25519", "sign", "1d")
        signer = next(line.split(":")[9] for line in
                      command("gpg", "--with-colons", "--list-keys").splitlines() if line.startswith("fpr:"))
        public = directory / "fixture.pub"
        command("gpg", "--armor", "--output", str(public), "--export", signer)
        command("rpmkeys", "--import", str(public))
        installed = build(directory, 1, original)
        available = build(directory, 2, upgrades)
        command("rpmsign", "--define", f"_openpgp_sign_id {signer}", "--addsign", *installed, *available)
        command("rpm", "-i", *installed)
        for package in available:
            shutil.copy(package, REPO)
        command("gpgconf", "--kill", "gpg-agent")
        del os.environ["GNUPGHOME"]
    command("createrepo_c", "--quiet", str(REPO))
    command("dnf5", "--no-plugins", "--quiet", "makecache")


def change(name, current="1-1", target="2-1", arch="noarch"):
    return dict(name=f"duo-{name}", arch=arch, current=current, target=target)


def installed():
    return sorted(command("rpm", "-qa", "--qf", r"%{name}|%{arch}|%{evr}\n").splitlines())


def request(scope, **kwargs):
    data = json.dumps(dict(schema=1, **kwargs))
    output = command(*SUDO, scope, input=data, user=ACCOUNT, group=ACCOUNT, extra_groups=[])
    return json.loads(output)


def preview(targets, error=None):
    reply = request("upgrade" if targets else "refresh", action="preview",
                    targets=targets, id=str(uuid.uuid4()), issued=0)
    assert reply.get("error") == error, reply
    return reply.get("plan")


def execute(plan, result="success"):
    fields = {key: plan[key] for key in ("id", "issued", "digest", "targets")}
    reply = request(plan["scope"], action="execute", **fields)
    if result in ("busy", "changed"):
        assert reply.get("error") == result, reply
        return
    record, = reply["records"]
    assert record["result"] == result and record["plan"] == plan, reply
    assert request(plan["scope"], action="execute", **fields) == reply
    assert request(plan["scope"], action="status", id=plan["id"]) == reply


def snapshot(paths=(Path("/usr/lib/sysimage/rpm"), Path("/usr/lib/sysimage/libdnf5"),
                    CACHE, Path("/var/lib/dnf"))):
    return {p: (p.stat().st_mtime_ns, sha256(p.read_bytes()).digest())
            for directory in paths for p in directory.rglob("*") if p.is_file()}


def check():
    Path("/etc/machine-id").write_text(uuid.uuid4().hex + "\n")
    ADMIN.mkdir(parents=True)
    Path("/var/lib/duo-packages").mkdir(mode=0o700)
    for name in ("operate", "dnf5_backend.py"):
        shutil.copy(Path("/admin", name), ADMIN)
    command("useradd", "-M", ACCOUNT)
    rules = Path("/etc/sudoers.d/duo-test")
    rules.write_text(f"{ACCOUNT} ALL=(root) NOPASSWD: {ADMIN}/operate dnf5 refresh, {ADMIN}/operate dnf5 upgrade\n")
    rules.chmod(0o440)
    Path("/etc/duo-packages.allow").write_text(f"{ACCOUNT} dnf5 refresh\n{ACCOUNT} dnf5 upgrade\n")
    denied = subprocess.run([*SUDO, "refresh"], user="nobody", group="nobody",
                            extra_groups=[], input="", text=True, capture_output=True)
    assert denied.returncode and not denied.stdout, denied
    first, second = change("first"), change("second")
    before = installed()
    files = snapshot()
    refresh = preview([])
    assert refresh["repositories"] == ["duo"] and not refresh["changes"], refresh
    single = preview([first])
    shared = change("shared", current="")
    assert single["changes"] == [first, shared], single
    batch = preview([first, second])
    assert batch["changes"] == [first, second, shared], batch
    replace = preview([change("replace")])
    assert replace["changes"] == [change("obsolete", target=""), change("replace")], replace
    preview([change("held")], "conflict")
    preview([change("dependent")], "conflict")
    preview([second, change("conflict")], "conflict")
    preview([change("first", target="3-1")], "conflict")
    preview([change("first", current="0-1")], "changed")
    preview([change("first", arch="x86_64")], "changed")
    after = snapshot()
    assert files == after, [p for p in files.keys() | after.keys() if files.get(p) != after.get(p)]

    import libdnf5
    if hasattr(libdnf5.base.Base, "lock_system_repo"):
        base = libdnf5.base.Base()
        assert base.lock_system_repo(libdnf5.utils.LockAccess_WRITE, libdnf5.utils.LockBlocking_NON_BLOCKING)
        execute(refresh, "busy")
        execute(single, "busy")
        base.unlock_system_repo()
    else:
        with open("/run/dnf/rpmtransaction.lock", "a") as lock:
            fcntl.lockf(lock, fcntl.LOCK_EX)
            execute(refresh, "busy")
            execute(single, "busy")
    assert before == installed(), "busy manager changed installed RPMs"
    original = SOURCE.read_text()
    # Keep the metadata unexpired so a matching repo ID cannot hide the
    # configuration change behind a generic stale-cache error.
    stamp = SOURCE.stat().st_mtime_ns
    SOURCE.write_text(original.replace("name=Duo fixture", "name=Changed"))
    os.utime(SOURCE, ns=(stamp, stamp))
    # Opening the live RPM database can update SQLite's shared memory file.
    # Check package versions and the full repository cache independently.
    cached = snapshot([CACHE])
    execute(refresh, "changed")
    execute(single, "changed")
    assert cached and cached == snapshot([CACHE]), "stale plans changed the repository cache"
    assert before == installed(), "stale plans changed installed RPMs"
    SOURCE.write_text(original + "\n[unreachable]\nname=Absent\nbaseurl=file:///unavailable\nenabled=1\n")
    failed = preview([])
    assert failed["repositories"] == ["duo", "unreachable"]
    execute(failed, "partial")
    assert before == installed(), "partial refresh changed installed RPMs"
    SOURCE.write_text(original)
    execute(preview([]))
    assert before == installed(), "refresh changed installed RPMs"

    execute(preview([change("replace")]))
    current = installed()
    assert "duo-replace|noarch|2-1" in current and "duo-obsolete|noarch|1-1" not in current
    execute(batch, "changed")
    assert current == installed(), "stale batch changed installed RPMs"
    execute(preview([first, second]))
    current = installed()
    assert all(f"duo-{name}|noarch|2-1" in current for name in ("first", "second", "shared"))
    assert "duo-held|noarch|1-1" in current
    execute(preview([change("broken")]), "partial")
    assert "duo-broken|noarch|2-1" in installed(), "scriptlet did not run"
    print("DNF5 preview, refresh, locks, stale plans, signed upgrades, dependencies, replay and partial results passed")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--image", help="Fedora image with python3-libdnf5 and RPM build/signing tools")
    parser.add_argument("--platform", default="linux/amd64")
    args = parser.parse_args()
    image = args.image or command("docker", "build", "-q", "--platform", args.platform, "-", input=(
        "FROM fedora:43\n"
        "RUN dnf5 -y install python3-libdnf5 createrepo_c rpm-build gnupg2 rpm-sign sudo shadow-utils "
        "&& dnf5 clean all\n"
    )).strip()
    test = Path(__file__).resolve()
    subprocess.run([
        "docker", "run", "--rm", "--network", "none", "--platform", args.platform,
        "-e", "DUO_DNF_FIXTURE=1", "-v", f"{test}:/test.py:ro",
        "-v", f"{test.parents[1] / 'admin'}:/admin:ro",
        image, "/usr/bin/python3", "-I", "/test.py", "check",
    ], check=True)


if __name__ == "__main__":
    if sys.argv[1:] in (["seed"], ["check"]):
        if os.environ.get("DUO_DNF_FIXTURE") != "1" or not Path("/.dockerenv").is_file():
            raise RuntimeError("Only run inside a disposable Docker container.")
        seed()
        if sys.argv[1] == "check":
            check()
    else:
        main()
