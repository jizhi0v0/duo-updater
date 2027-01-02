"""Exercise the native probe against a renamed local build and a synthetic index."""
import hashlib
import json
import os
from pathlib import Path
import platform
import subprocess
import sys
import tempfile

import observations


def digest(data):
    return hashlib.sha256(data).hexdigest()


def encode(index):
    return (json.dumps(index, sort_keys=True, separators=(",", ":")) + "\n").encode()


def snapshot(home):
    return {
        path.relative_to(home): (path.lstat().st_ctime_ns, path.lstat().st_mode,
                                 os.readlink(path) if path.is_symlink() else
                                 digest(path.read_bytes()) if path.is_file() else None)
        for path in home.rglob("*")
    }


def verify(binary, home):
    directory = home / ".local/bin"
    directory.mkdir(parents=True)
    data = binary.read_bytes()
    renamed = directory / "renamed"
    renamed.write_bytes(data)
    renamed.chmod(0o755)
    os.link(renamed, directory / "alias")
    decoy = directory / "example"
    decoy.write_bytes(data[:-1] + bytes([data[-1] ^ 1]))
    decoy.chmod(0o755)
    before = snapshot(home)

    def run(args, stdin=b"", *, reject=False):
        result = subprocess.run([binary, *args], env={"HOME": str(home), "PATH": "/nonexistent"},
                                input=stdin, timeout=20, capture_output=True)
        if reject:
            assert result.returncode and not result.stdout, result
            return
        result.check_returncode()
        return list(map(json.loads, result.stdout.splitlines()))

    caps, = run(["capabilities", "--json"])
    assert caps["backend"] == "none" and caps["operations"] == {}
    assert caps["fingerprintIndexStdin"] is True
    assert caps["directory"]["sources"] == [
        {"id": "fingerprints", "group": "CLI", "operations": {"list": [3]}}]
    entry = dict(name="example", version="1.2.3", sha256=digest(data), size=len(data),
                 arch=platform.machine(), publisher="example/tool")
    command = ["list", "--source", "fingerprints", "--json", "--schema", "3"]
    for slot, revision in [("current", 4), ("previous", 3)]:
        raw = encode(dict(schema=1, revision=revision, entries=[entry]))
        args = command + ["--index-stdin", slot, digest(raw)]
        header, row = run(args, raw)
        assert header == dict(schemaVersion=3, platform="linux", source="fingerprints", command="list",
                              indexState=slot, indexRevision=revision, rowCount=1, unmatched=1)
        reference = digest(f"{renamed.stat().st_dev}:{renamed.stat().st_ino}:{digest(data)}".encode())
        assert row == dict(name=entry["name"], installedVersion="1.2.3", entryID=reference,
                           publisher=entry["publisher"], architecture=entry["arch"],
                           size=len(data), sha256=digest(data), installation="unknown")
    run(command, raw, reject=True)
    run(args, raw + b" ", reject=True)
    run(["check", *args[1:]], raw, reject=True)
    run(command + ["--index-stdin", "other", digest(raw)], raw, reject=True)
    conflict = encode(dict(schema=1, revision=4, entries=[entry, dict(entry, name="other")]))
    run(command + ["--index-stdin", "current", digest(conflict)], conflict, reject=True)
    assert before == snapshot(home)
    assert caps["fingerprintObservations"] == [4]
    assert caps["fingerprintBindings"] == [1]
    observations.verify(run, home, entry, encode(dict(schema=1, revision=4, entries=[entry])), snapshot)


if __name__ == "__main__":
    with tempfile.TemporaryDirectory() as root:
        verify(Path(sys.argv[1]).resolve(), Path(root).resolve())
    print("Native fingerprint listing, slot binding, rejection and read-only checks passed")
