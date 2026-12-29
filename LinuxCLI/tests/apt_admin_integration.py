#!/usr/bin/env python3
"""Exercise the installed APT backend with real packages in a disposable Ubuntu."""

import argparse
from contextlib import contextmanager
from hashlib import sha256
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile


REPO = Path("/var/tmp/duo-apt-repo")
SOURCES = Path("/etc/apt/sources.list")
LISTS = Path("/var/lib/apt/lists")
STATUS = Path("/var/lib/dpkg/status")
SOURCE = f"deb [trusted=yes] file:{REPO} ./\n"


def command(*args):
    return subprocess.check_output(args, text=True, stderr=subprocess.STDOUT)


def build(name, version, extra="", broken=False):
    control = (
        f"Package: {name}\nVersion: {version}\nArchitecture: all\n"
        "Maintainer: Duo fixture <fixture@example.invalid>\n"
        "Description: Duo package operation fixture\n" + extra
    )
    with tempfile.TemporaryDirectory() as stage:
        metadata = Path(stage, "DEBIAN")
        metadata.mkdir()
        (metadata / "control").write_text(control)
        if broken:
            script = metadata / "postinst"
            script.write_text("#!/bin/sh\nexit 1\n")
            script.chmod(0o755)
        deb = REPO / f"{name}_{version}.deb"
        command("dpkg-deb", "--build", stage, str(deb))
    return (f"{control}Filename: ./{deb.name}\nSize: {deb.stat().st_size}\n"
            f"SHA256: {sha256(deb.read_bytes()).hexdigest()}\n\n")


def seed():
    if os.environ.get("DUO_APT_FIXTURE") != "1" or not Path("/.dockerenv").is_file():
        raise RuntimeError("Only run inside a disposable Docker container.")
    REPO.mkdir()
    for source in Path("/etc/apt/sources.list.d").iterdir():
        if source.suffix in (".list", ".sources"):
            source.unlink()
    SOURCES.write_text(SOURCE)
    names = ["duo-first", "duo-second", "duo-held", "duo-replace", "duo-obsolete",
             "duo-broken", "duo-conflict", "duo-dependent", "duo-protected", "duo-risky"]
    for name in names:
        build(name, "1", "Protected: yes\n" if name == "duo-protected" else "")
    command("dpkg", "-i", *(str(REPO / f"{name}_1.deb") for name in names))
    command("apt-mark", "hold", "duo-held")
    command("apt-mark", "auto", "duo-first")
    (REPO / "Packages").write_text("".join([
        build("duo-first", "2", "Depends: duo-shared\n"),
        build("duo-second", "2", "Depends: duo-shared\n"),
        build("duo-shared", "2"),
        build("duo-held", "2"),
        build("duo-dependent", "2", "Depends: duo-held (>= 2)\n"),
        build("duo-replace", "2", "Conflicts: duo-obsolete\n"),
        build("duo-broken", "2", broken=True),
        build("duo-risky", "2", "Conflicts: duo-protected\n"),
        build("duo-conflict", "2", "Conflicts: duo-second (>= 2)\n"),
    ]))
    command("apt-get", "-o", "APT::Update::Error-Mode=any", "update")


def operation(targets, plan=None, error=None, *, change_during_download=False):
    # The production helper processes a single request before exiting. Use a
    # fresh process so process-local locks and apt configuration do not leak.
    result = subprocess.run(
        ["/usr/bin/python3", "-I", __file__, "backend"],
        input=json.dumps([targets, plan, change_during_download]), text=True, capture_output=True,
    )
    assert result.returncode == 0, (result.stderr, result.stdout)
    actual = json.loads(result.stdout)
    assert actual.get("error") == error, (actual, error, result.stderr)
    if not error and plan is not None:
        assert actual["plan"] == plan, (actual, plan)
    return actual.get("plan")


def backend():
    sys.path.insert(0, "/admin")
    import apt_backend
    targets, expected, change_during_download = json.load(sys.stdin)
    result = {}

    if change_during_download:
        # Change only the source file after a real successful fetch. Exercise
        # the ordinary install path and check the actual dpkg database below.
        fetch = apt_backend.apt.Cache._fetch_archives

        def fetch_and_change(*args, **kwargs):
            value = fetch(*args, **kwargs)
            SOURCES.write_text("deb [trusted=yes] file:/var/tmp/replacement ./\n")
            return value

        apt_backend.apt.Cache._fetch_archives = fetch_and_change

    def authorize(repositories, changes, state):
        actual = [repositories, changes, state]
        result["plan"] = actual
        if expected is not None and actual != expected:
            raise RuntimeError("changed")
        return expected is not None

    output = os.dup(1)
    os.dup2(2, 1)
    try:
        apt_backend.run(targets, authorize, execute=expected is not None)
    except RuntimeError as exc:
        result["error"] = str(exc)
    os.write(output, json.dumps(result).encode())


def change(name, current="1", target="2", arch="all"):
    return {"name": f"duo-{name}", "arch": arch, "current": current, "target": target}


def snapshot():
    files = [STATUS, SOURCES, Path("/var/lib/apt/extended_states")]
    files.extend(LISTS.rglob("*"))
    return {str(p): (p.stat().st_mtime_ns, sha256(p.read_bytes()).digest() if p.is_file() else None)
            for p in files}


@contextmanager
def busy(lock):
    import fcntl
    with open(lock, "a") as file:
        fcntl.lockf(file, fcntl.LOCK_EX)
        yield


def check():
    seed()
    one, two = change("first"), change("second")
    before = snapshot()
    single = operation([one])
    assert single[1] == [one, change("shared", current="")], single
    batch = operation([one, two])
    assert batch[1] == [one, two, change("shared", current="")], batch
    assert operation([change("replace")])[1] == [change("obsolete", target=""), change("replace")]
    for wrong in (change("first", arch="amd64"), change("first", target="3"),
                  change("first", current="0")):
        operation([wrong], error="changed")
    operation([change("held")], error="conflict")
    operation([change("risky")], error="conflict")
    operation([change("dependent")], error="conflict")
    operation([two, change("conflict")], error="conflict")
    refresh = operation([])
    assert refresh[0] == ["APT #1"] and not refresh[1], refresh
    assert before == snapshot()

    for lock in (LISTS / "lock", STATUS.parent / "lock-frontend"):
        with busy(lock):
            operation([], refresh, "busy")
            operation([one], single, "busy")
    with busy("/var/cache/apt/archives/lock"):
        operation([one], single, "busy")
    assert snapshot()[str(STATUS)] == before[str(STATUS)]

    operation([one], single, "partial", change_during_download=True)
    assert "replacement" in SOURCES.read_text()
    assert snapshot()[str(STATUS)] == before[str(STATUS)]
    SOURCES.write_text(SOURCE)

    # Trigger a real refresh with a new local index and an unreachable second
    # repository. The successful first source must not hide the partial result.
    SOURCES.write_text(SOURCE + "deb [trusted=yes] http://127.0.0.1:9/invalid ./\n")
    changed = snapshot()
    operation([one], single, "changed")
    operation([], refresh, "changed")
    assert snapshot() == changed, "stale APT plans changed package or repository state"
    incomplete = operation([])
    assert incomplete[0] == ["APT #1", "APT #2"]
    with (REPO / "Packages").open("a") as index:
        index.write(build("duo-added", "1"))
    operation([], incomplete, "partial")
    assert "duo-added" in command("apt-cache", "show", "duo-added")
    assert snapshot()[str(STATUS)] == before[str(STATUS)]
    SOURCES.write_text(SOURCE)
    operation([], operation([]))
    assert snapshot()[str(STATUS)] == before[str(STATUS)]

    # A republished archive with unchanged package names, versions and source
    # labels must also invalidate the previous confirmation.
    stale = operation([one])
    index = REPO / "Packages"
    _, remaining = index.read_text().split("\n\n", 1)
    index.write_text(build("duo-first", "2", "Depends: duo-shared\nSection: misc\n") + remaining)
    operation([], operation([]))
    replacement = operation([one])
    assert replacement[:2] == stale[:2] and replacement[2] != stale[2]
    operation([one], stale, "changed")
    assert snapshot()[str(STATUS)] == before[str(STATUS)]

    # A single confirmed upgrade installs its new dependency. An older batch
    # confirmation then has a stale source version and must leave 'second' alone.
    operation([one], replacement)
    assert command("dpkg-query", "-W", "duo-first", "duo-shared") == "duo-first\t2\nduo-shared\t2\n"
    assert command("apt-mark", "showauto", "duo-first") == "duo-first\n"
    operation([one, two], batch, "changed")
    assert command("dpkg-query", "-W", "duo-second") == "duo-second\t1\n"
    more = [two, change("replace")]
    operation(more, operation(more))
    assert command("dpkg-query", "-W", "duo-replace", "duo-second") == "duo-replace\t2\nduo-second\t2\n"
    assert command("dpkg-query", "-W", "duo-held") == "duo-held\t1\n"
    assert "duo-obsolete" not in command("dpkg-query", "-W")
    broken = [change("broken")]
    operation(broken, operation(broken), "partial")
    assert "half-configured" in command("dpkg-query", "-W", "-f=${Status}", "duo-broken")
    print("APT refresh, locks, stale plans, solver, dependency, single, batch and partial results passed")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--image", help="Prebuilt Ubuntu image with python3-apt")
    parser.add_argument("--platform", default="linux/amd64")
    args = parser.parse_args()
    image = args.image or subprocess.check_output([
        "docker", "build", "-q", "--platform", args.platform, "-"
    ], text=True, input=(
        "FROM ubuntu:24.04\n"
        "RUN apt-get update && DEBIAN_FRONTEND=noninteractive apt-get install -y "
        "--no-install-recommends python3-apt && rm -rf /var/lib/apt/lists/*\n"
    )).strip()
    test = Path(__file__).resolve()
    subprocess.run([
        "docker", "run", "--rm", "--network", "none", "--platform", args.platform,
        "-e", "DUO_APT_FIXTURE=1", "-e", "DEBIAN_FRONTEND=noninteractive",
        "-v", f"{test}:/test.py:ro", "-v", f"{test.parents[1] / 'admin'}:/admin:ro",
        image, "/usr/bin/python3", "-I", "/test.py", "check",
    ], check=True)


if __name__ == "__main__":
    if sys.argv[1:] == ["backend"]:
        backend()
    elif sys.argv[1:] == ["check"]:
        check()
    else:
        main()
