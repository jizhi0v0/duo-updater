#!/usr/bin/env python3
"""Exercise the release ELF with real dpkg and APT, without a network."""

import argparse
import datetime as dt
import email.utils
import gzip
import hashlib
import json
import shutil
from pathlib import Path
import subprocess
import tempfile


def write(path, value):
    path.write_text(value, encoding="utf-8")


def package(name, architecture, version, status=None, multi_arch=False):
    fields = {
        "Package": name,
        "Architecture": architecture,
        "Version": version,
        "Maintainer": "Duo fixture <fixture@example.invalid>",
        "Description": "Offline Duo fixture",
    }
    if status is not None:
        fields["Status"] = status
    if multi_arch:
        fields["Multi-Arch"] = "same"
    return "".join(f"{key}: {value}\n" for key, value in fields.items()) + "\n"


def repository(root, host, rows, valid_until=None):
    release = (
        "Suite: stable\nCodename: stable\n"
        f"Architectures: {' '.join(rows)}\nComponents: main\n"
        "Date: Tue, 01 Dec 2026 02:30:00 +0000\n"
    )
    if valid_until:
        release += f"Valid-Until: {email.utils.format_datetime(valid_until)}\n"
    release += "SHA256:\n"
    for arch, text in rows.items():
        key = f"main/binary-{arch}/Packages"
        data = text.encode()
        compressed = gzip.compress(data, mtime=0)
        stem = f"{host}_dists_stable_{key.replace('/', '_')}"
        (root / "lists" / f"{stem}.gz").write_bytes(compressed)
        release += (
            f" {hashlib.sha256(data).hexdigest()} {len(data)} {key}\n"
            f" {hashlib.sha256(compressed).hexdigest()} {len(compressed)} {key}.gz\n"
        )
    write(root / "lists" / f"{host}_dists_stable_Release", release)


def seed(root, native, foreign):
    root.chmod(0o755)
    for directory in ("dpkg", "lists", "cache", "apt.conf.d"):
        (root / directory).mkdir()
    write(root / "dpkg/status", "".join([
        package("duo-shared", native, "1:2.0~rc1-3", "hold ok installed", True),
        package("duo-shared", foreign, "1:2.0~rc1-3", "install ok installed", True),
        package("duo-independent", "all", "1.0-1", "install ok installed"),
        package("duo-pinned", native, "2.0-1", "install ok installed"),
        package("duo-unavailable", native, "1.0-1", "install ok installed"),
        package("duo-removed", native, "1.0-1", "deinstall ok config-files"),
    ]))
    write(root / "apt.conf", f"""
APT::Architecture "{native}";
APT::Architectures {{ "{native}"; "{foreign}"; }};
Dir::State::status "/fixture/dpkg/status";
Dir::State::extended_states "/fixture/extended_states";
Dir::State::lists "/fixture/lists";
Dir::Etc::parts "/fixture/apt.conf.d";
Dir::Etc::main "/fixture/no-apt.conf";
Dir::Etc::sourcelist "/fixture/sources.list";
Dir::Etc::sourceparts "/fixture/apt.conf.d";
Dir::Etc::preferences "/fixture/preferences";
Dir::Etc::preferencesparts "/fixture/apt.conf.d";
Dir::Cache "/fixture/cache";
Dir::Cache::pkgcache "pkgcache.bin";
Dir::Cache::srcpkgcache "srcpkgcache.bin";
""")
    write(root / "preferences", """
Package: duo-pinned
Pin: version 1.*
Pin-Priority: 1001

Package: duo-unavailable
Pin: version *
Pin-Priority: -1
""".lstrip())
    sources = (
        "deb https://first.invalid stable main\n"
        f"deb [arch={native}] https://second.invalid stable main\n"
    )
    write(root / "sources.list", sources)
    until = dt.datetime.now(dt.timezone.utc).replace(microsecond=0) + dt.timedelta(days=7)
    repository(root, "first.invalid", {
        native: "".join([
            package("duo-shared", native, "1:2.0-3", multi_arch=True),
            package("duo-independent", "all", "1.1-1"),
            package("duo-pinned", native, "1.0-1"),
            package("duo-pinned", native, "3.0-1"),
            package("duo-unavailable", native, "2.0-1"),
        ]),
        foreign: package("duo-shared", foreign, "1:2.1-1", multi_arch=True),
    }, until)
    repository(root, "second.invalid", {
        native: package("duo-shared", native, "1:2.0-3", multi_arch=True),
    })
    return sources, until


def snapshot(root):
    return {
        str(path.relative_to(root)): (
            path.stat().st_mtime_ns,
            hashlib.sha256(path.read_bytes()).digest() if path.is_file() else None,
        )
        for path in root.rglob("*")
    }


def verify(binary, image, platform, root):
    docker = ["docker", "run", "--rm", "--platform", platform, "--network", "none"]
    native = subprocess.check_output([*docker, image, "dpkg", "--print-architecture"],
                                     text=True).strip()
    foreign = "i386" if native == "amd64" else "amd64"
    root.chmod(0o755)
    full = root / "full"
    full.mkdir()
    sources, until = seed(full, native, foreign)

    def scenario(name):
        return Path(shutil.copytree(full, root / name))

    def run(*args, fixture=full, writable=False, failure=False):
        options = [] if writable else ["--read-only", "--user", "65534:65534"]
        mount_mode = "rw" if writable else "ro"
        completed = subprocess.run(
            [*docker,
             *options, "--tmpfs", "/tmp:mode=1777", "-v", f"{binary}:/duo:ro", "-v", f"{fixture}:/fixture:{mount_mode}",
             "-e", "APT_CONFIG=/fixture/apt.conf", image,
             *args],
            text=True, capture_output=True,
        )
        if failure:
            assert completed.returncode and not completed.stdout and completed.stderr, completed
            return completed.stderr
        assert completed.returncode == 0, completed
        return completed.stdout

    caps = json.loads(run("/duo", "capabilities", "--json"))
    ids = [source["id"] for source in caps["directory"]["sources"]]
    assert caps["backend"] == "apt" and ids[0] == "apt"
    if native in {"amd64", "arm64"}:
        assert caps["fingerprintIndexStdin"] is True and ids[-1] == "fingerprints"
    else:
        assert "fingerprintIndexStdin" not in caps and "fingerprints" not in ids

    def invoke(command, **kwargs):
        rows = [json.loads(line) for line in run("/duo", command, "--json", **kwargs).splitlines()]
        assert rows.pop(0) == {"schemaVersion": 1, "platform": "linux", "command": command}
        return rows

    # Run both operations twice in one isolated account. Count the actual dpkg
    # reads so byte-identical list output alone cannot pass this regression test.
    cached = scenario("cached")
    (cached / "bin").mkdir()
    (cached / "dpkg/updates").mkdir()
    write(cached / "journal-record", package("duo-pinned", native, "9.0-1", "install ok installed"))
    dpkg = cached / "bin/dpkg-query"
    write(dpkg, '#!/bin/sh\nprintf "query\\n" >> /fixture/queries\nexec /usr/bin/dpkg-query "$@"\n')
    dpkg.chmod(0o755)
    journal_list = run("/bin/sh", "-ec", """
        mkdir /var/tmp/managed
        cp /duo /var/tmp/managed/duo
        export PATH=/fixture/bin:/usr/sbin:/usr/bin:/sbin:/bin
        for operation in list check; do
            /var/tmp/managed/duo "$operation" --json --schema 1 --cache > "/fixture/$operation.first" &
            first=$!
            /var/tmp/managed/duo "$operation" --json --schema 1 --cache > "/fixture/$operation.second" &
            wait "$first"
            wait "$!"
            cmp "/fixture/$operation.first" "/fixture/$operation.second"
        done
        test "$(wc -l < /fixture/queries)" -eq 2
        mv /fixture/journal-record /fixture/dpkg/updates/0000
        /var/tmp/managed/duo list --json --schema 1 --cache
    """, fixture=cached, writable=True)
    journal_rows = [json.loads(line) for line in journal_list.splitlines()[1:]]
    assert next(row for row in journal_rows if row["name"] == "duo-pinned")["installedVersion"] == "9.0-1"

    matching = scenario("matching-indexes")
    (matching / "lists").rename(matching / "other-lists")
    (matching / "lists").mkdir()
    with (matching / "apt.conf").open("a") as config:
        for tool in ("apt-cache", "apt-get"):
            config.write(f'Binary::{tool}::Dir::State::lists "/fixture/other-lists";\n')
    assert invoke("check", fixture=matching)[-1]["complete"]

    split_indexes = scenario("split-indexes")
    with (split_indexes / "apt.conf").open("a") as config:
        config.write('Binary::apt-cache::Dir::State::lists "/fixture/other-lists";\n')
    (split_indexes / "other-lists").mkdir()
    assert "inconsistent APT" in run("/duo", "check", "--json", fixture=split_indexes, failure=True)

    binary_pins = scenario("binary-pins")
    with (binary_pins / "apt.conf").open("a") as config:
        config.write('Binary::apt-cache::Dir::Etc::preferences "/fixture/alternate-pins";\n')
    shutil.copyfile(binary_pins / "preferences", binary_pins / "alternate-pins")
    pinned, unpinned = run("/bin/sh", "-ec", """
        mkdir /var/tmp/managed
        cp /duo /var/tmp/managed/duo
        /var/tmp/managed/duo check --json --schema 1 --cache
        printf '%s\\n' '---'
        : > /fixture/alternate-pins
        /var/tmp/managed/duo check --json --schema 1 --cache
    """, fixture=binary_pins, writable=True).split("---\n")
    assert "duo-pinned" not in pinned and "duo-pinned" in unpinned

    # The standalone path remains usable on a read-only filesystem even when a
    # managed caller requests caching.
    assert run("/duo", "list", "--json", "--schema", "1", "--cache") == run("/duo", "list", "--json")

    marked = scenario("automatic")
    write(marked / "extended_states", (
        f"Package: duo-shared\nArchitecture: {foreign}\nAuto-Installed: 1\n\n"
        f"Package: duo-independent\nArchitecture: {native}\nAuto-Installed: 1\n\n"
    ))
    alternate = Path(shutil.copytree(marked, root / "alternate"))
    write(alternate / "empty-status", "")
    with (alternate / "apt.conf").open("a") as config:
        config.write('Binary::apt-mark::Dir::State::status "/fixture/empty-status";\n')
    assert "duo-independent" not in run("/duo", "list", "--json", "--manual-only", fixture=alternate)
    denied = scenario("denied-marks")
    with (denied / "apt.conf").open("a") as config:
        config.write('Dir::State::extended_states "/root/extended_states";\n')
    for operation in ("list", "check"):
        run("/duo", operation, "--json", "--manual-only", fixture=denied, failure=True)
    before = snapshot(marked)
    for operation in ("list", "check"):
        wire = run("/duo", operation, "--json", "--schema", "1", "--manual-only", fixture=marked)
        rows = [json.loads(line) for line in wire.splitlines()[1:]]
        if operation == "check":
            assert rows.pop()["complete"]
        ids = {(row["name"], row["architecture"]) for row in rows}
        expected = {("duo-shared", native)}
        if operation == "list":
            expected.update({("duo-pinned", native), ("duo-unavailable", native)})
        assert ids == expected, rows
    assert snapshot(marked) == before
    run("/bin/sh", "-ec", """
        mkdir /var/tmp/manual
        cp /duo /var/tmp/manual/duo
        cd /var/tmp/manual
        for operation in list check; do
            ./duo "$operation" --json --schema 1 --cache > full
            ./duo "$operation" --json --schema 1 --cache --manual-only > manual
            grep -q duo-independent full
            ! grep -q duo-independent manual || exit 1
        done
        : > /fixture/extended_states
        for operation in list check; do
            ./duo "$operation" --json --schema 1 --cache --manual-only > changed
            grep -q duo-independent changed
        done
    """, fixture=marked, writable=True)

    inventory = invoke("list")
    assert len(inventory) == 5 and all(row["name"] != "duo-removed" for row in inventory), inventory
    assert [row["architecture"] for row in inventory if row["held"]] == [native], inventory

    check = invoke("check")
    entries = {(row["name"], row["architecture"]): row for row in check[:-1]}
    assert {key: row["candidateVersion"] for key, row in entries.items()} == {
        ("duo-shared", native): "1:2.0-3",
        ("duo-shared", foreign): "1:2.1-1",
        ("duo-independent", "all"): "1.1-1",
    }, entries
    assert entries["duo-shared", native]["held"], entries
    assert entries["duo-shared", native]["candidateSources"] == [
        f"https://first.invalid stable/main {native} Packages",
        f"https://second.invalid stable/main {native} Packages",
    ], entries
    summary = check[-1]
    assert summary["complete"] and summary["indexCoverage"] == "complete", summary
    first, second = summary["repositories"]
    assert first["date"] == "2026-12-01T02:30:00Z", first
    assert dt.datetime.fromisoformat(first["validUntil"]) == until, first
    assert second["validUntil"] is None, second
    assert "3 newer candidate(s)" in run("/duo", "check")

    without_parts = scenario("disabled-source-parts")
    configuration = without_parts / "apt.conf"
    write(configuration, configuration.read_text().replace(
        'Dir::Etc::sourceparts "/fixture/apt.conf.d";', 'Dir::Etc::sourceparts "/dev/null";',
    ))
    without_parts_check = invoke("check", fixture=without_parts)
    assert without_parts_check[:-1] == check[:-1] and without_parts_check[-1]["complete"]

    for mode, settings in (
        ("empty-pins", 'Dir::Etc::preferences "";\nDir::Etc::preferencesparts "";\n'),
        ("clear-pins", "#clear Dir::Etc::preferences;\n#clear Dir::Etc::preferencesparts;\n"),
    ):
        without_pins = scenario(mode)
        configuration = without_pins / "apt.conf"
        write(configuration, configuration.read_text() + settings)
        assert invoke("list", fixture=without_pins) == inventory
        unpinned = invoke("check", fixture=without_pins)
        pinned = next(row for row in unpinned[:-1] if row["name"] == "duo-pinned")
        assert pinned["candidateVersion"] == "3.0-1" and unpinned[-1]["complete"], unpinned

    missing_status = scenario("missing-status")
    (missing_status / "dpkg/status").unlink()
    for command in ("list", "check"):
        diagnostic = run("/duo", command, "--json", fixture=missing_status, failure=True)
        assert "cannot stat dpkg status" in diagnostic, diagnostic

    unreadable_source = scenario("unreadable-source")
    private_list = unreadable_source / "apt.conf.d/private.list"
    write(private_list, sources.splitlines()[0] + "\n")
    private_list.chmod(0o000)
    write(unreadable_source / "sources.list", sources.splitlines()[1] + "\n")
    diagnostic = run("/duo", "check", "--json", fixture=unreadable_source, failure=True)
    assert "could not read all of its inputs" in diagnostic, diagnostic

    cache_control = scenario("cache-control")
    run("apt-cache", "gencaches", fixture=cache_control, writable=True)
    assert (cache_control / "cache/pkgcache.bin").is_file(), "APT cache control did not write"

    before = snapshot(full)
    assert invoke("list", writable=True) == inventory
    assert invoke("check", writable=True)[:-1] == check[:-1]
    assert snapshot(full) == before, "the writable APT or dpkg fixture changed"

    partial_fixture = scenario("partial")
    write(partial_fixture / "sources.list",
          sources + f"deb [arch={native}] https://missing.invalid stable main\n")
    (partial_fixture / f"lists/first.invalid_dists_stable_main_binary-{foreign}_Packages.gz").unlink()
    partial = invoke("check", fixture=partial_fixture)[-1]
    assert not partial["complete"] and partial["indexCoverage"] == "partial", partial
    assert any(repo["source"].startswith("https://missing.invalid/") and
               repo["indexes"][0]["file"] is None for repo in partial["repositories"]), partial

    assert any(index["architecture"] == foreign and index["file"] is None
               for index in partial["repositories"][0]["indexes"]), partial

    inline_hash = scenario("inline-hash")
    release = inline_hash / "lists/second.invalid_dists_stable_Release"
    header, checksums = release.read_text().split("SHA256:\n")
    write(release, f"{header}SHA256: {checksums.splitlines()[0].strip()}\n")
    (inline_hash / f"lists/second.invalid_dists_stable_main_binary-{native}_Packages.gz").unlink()
    inline = invoke("check", fixture=inline_hash)[-1]
    assert not inline["complete"] and inline["indexCoverage"] == "partial", inline

    for case, component in (("component-alias", "Components: updates/main\n"),
                            ("no-components-field", "")):
        empty_arch = scenario(case)
        release = empty_arch / "lists/first.invalid_dists_stable_Release"
        headers = release.read_text().replace("Components: main\n", component)
        write(release, "".join(line for line in headers.splitlines(keepends=True)
                               if f"binary-{foreign}/Packages" not in line))
        (empty_arch / f"lists/first.invalid_dists_stable_main_binary-{foreign}_Packages.gz").unlink()
        coverage = invoke("check", fixture=empty_arch)[-1]
        assert coverage["complete"] and coverage["indexCoverage"] == "complete", coverage

    no_all_fixture = scenario("no-all")
    release = no_all_fixture / "lists/first.invalid_dists_stable_Release"
    write(release, release.read_text().replace(
        f"Architectures: {native} {foreign}",
        f"Architectures: all {native} {foreign}\nNo-Support-for-Architecture-all: Packages",
    ) + f" {'a' * 64} 100 main/binary-all/Packages\n")
    no_all = invoke("check", fixture=no_all_fixture)[-1]
    assert no_all["complete"], no_all

    expired_fixture = scenario("expired")
    release = expired_fixture / "lists/first.invalid_dists_stable_Release"
    write(release, release.read_text().replace(email.utils.format_datetime(until),
                                               "Thu, 01 Jan 1970 00:00:00 +0000"))
    expired = invoke("check", fixture=expired_fixture)[-1]
    assert not expired["complete"] and expired["repositories"][0]["expired"], expired

    expired_empty_fixture = scenario("expired-empty")
    repository(expired_empty_fixture, "second.invalid", {native: ""}, dt.datetime(
        1970, 1, 1, tzinfo=dt.timezone.utc,
    ))
    (expired_empty_fixture / f"lists/second.invalid_dists_stable_main_binary-{native}_Packages.gz").unlink()
    empty_expired = invoke("check", fixture=expired_empty_fixture)[-1]
    assert empty_expired["indexCoverage"] == "complete" and not empty_expired["complete"], empty_expired
    empty_repo = empty_expired["repositories"][1]
    assert empty_repo["expired"] and empty_repo["indexes"] == [], empty_repo

    dated_fixture = scenario("asctime")
    release = dated_fixture / "lists/first.invalid_dists_stable_Release"
    write(release, release.read_text().replace("Tue, 01 Dec 2026 02:30:00 +0000",
                                               "Tue Dec  1 02:30:00 2026"))
    assert invoke("check", fixture=dated_fixture)[-1]["repositories"][0]["date"] == first["date"]

    for name, path, replacement, operation in (
        ("changed-index", "lists/first.invalid_dists_stable_Release",
         (full / "lists/first.invalid_dists_stable_Release").read_text().replace(
             "Tue, 01 Dec 2026 02:30:00 +0000", "Wed, 02 Dec 2026 02:30:00 +0000"), "mv"),
        ("rewritten-index", "lists/first.invalid_dists_stable_Release",
         (full / "lists/first.invalid_dists_stable_Release").read_text().replace(
             "Tue, 01 Dec 2026 02:30:00 +0000", "Wed, 02 Dec 2026 02:30:00 +0000"), "cat"),
        ("changed-source", "sources.list", sources.splitlines()[0] + "\n", "mv"),
        ("changed-pin", "preferences", (full / "preferences").read_text().replace(
             "Pin-Priority: 1001", "Pin-Priority: 1"), "cat"),
        ("changed-empty-paths", "apt.conf", (full / "apt.conf").read_text(), "cat"),
        ("changed-config", "apt.conf", (full / "apt.conf").read_text() +
         'Dir::Etc::preferences "/fixture/alternate-pins";\n', "cat"),
        ("changed-binary-pin", "alternate-pins", "", "cat"),
        ("changed-status", "dpkg/status", (full / "dpkg/status").read_text() +
         package("duo-newly-installed", native, "1.0-1", "install ok installed"), "mv"),
    ):
        changing = scenario(name)
        if name == "changed-empty-paths":
            (changing / "empty-parts").mkdir()
            with (changing / "apt.conf").open("a") as config:
                for tool in ("apt-cache", "apt-get"):
                    config.write(f'Binary::{tool}::Dir::Etc::sourceparts "/fixture/empty-parts";\n')
        if name == "changed-binary-pin":
            with (changing / "apt.conf").open("a") as config:
                config.write('Binary::apt-cache::Dir::Etc::preferences "/fixture/alternate-pins";\n')
            shutil.copyfile(changing / "preferences", changing / "alternate-pins")
        (changing / "bin").mkdir()
        write(changing / "replacement", replacement)
        policy = changing / "bin/apt-cache"
        destination = f"/fixture/{path}"
        update = (f"mv /fixture/replacement {destination}" if operation == "mv"
                  else f"cat /fixture/replacement > {destination}")
        write(policy, f'#!/bin/sh\n/usr/bin/apt-cache "$@" && {update}\n')
        policy.chmod(0o755)
        diagnostic = run("env", "PATH=/fixture/bin:/usr/bin:/bin", "/duo", "check", "--json",
                         fixture=changing, writable=True, failure=True)
        assert "changed during the check" in diagnostic, diagnostic

    empty_fixture = scenario("empty")
    for path in (empty_fixture / "lists").iterdir():
        path.unlink()
    empty = invoke("check", fixture=empty_fixture)
    assert len(empty) == 1 and not empty[0]["complete"] and empty[0]["indexCoverage"] == "none", empty
    invalid_fixture = scenario("invalid")
    write(invalid_fixture / "sources.list", "invalid source line\n")
    run("/duo", "check", "--json", fixture=invalid_fixture, failure=True)
    print(f"{image} ({native}, {platform}): offline, read-only, writable, policy, package identities and index scenarios passed")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("binary", type=Path)
    parser.add_argument("image")
    parser.add_argument("--platform", default="linux/amd64")
    args = parser.parse_args()
    with tempfile.TemporaryDirectory(prefix="duo-linux-") as directory:
        verify(args.binary.resolve(), args.image, args.platform, Path(directory).resolve())
