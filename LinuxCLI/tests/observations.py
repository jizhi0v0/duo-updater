"""Exercise only the bounded ~/.local/bin scope. Run under the native integration fixture."""
import hashlib
import json
import os
from pathlib import Path


def token(domain, value, salt="a" * 64):
    return hashlib.sha256(b"duo-cli-v1\0" + domain.encode() + b"\0" + salt.encode() + b"\0" + value).hexdigest()


def verify(run, home, entry, raw, snapshot):
    directory = home / ".local/bin"
    catalog = hashlib.sha256(raw).hexdigest()
    command = ["list", "--source", "fingerprints", "--json", "--schema", "4",
               "--index-stdin", "current", catalog]
    request = dict(scopeSalt="a" * 64, scanID="b" * 64, entries=[], objects=[])

    def observe(**updates):
        info = dict(request, **updates)
        before = snapshot(home)
        header, *rows = run(command, json.dumps(info).encode() + b"\n" + raw)
        assert snapshot(home) == before
        assert header["scanID"] == info["scanID"] and header["catalogDigest"] == catalog
        assert header["rowCount"] == len(rows) and header["catalogRevision"] == 4
        assert header["coverage"]["scope"] == "userBin"
        assert header["schemaVersion"] == 4 and header["command"] == "list"
        assert set(header) == {"scanID", "catalogDigest", "rowCount", "catalogRevision", "coverage",
                               "schemaVersion", "command", "platform", "source", "unmatched"}
        assert set(header["coverage"]) <= {"scope", "state", "reasons", "rootToken"}
        for row in rows:
            assert set(row) <= {"objectToken", "entryToken", "observation", "linkKind", "artifactID"}
            assert entry["sha256"] not in row.values()
            for key in ("objectToken", "entryToken", "artifactID"):
                if key in row:
                    assert len(row[key]) == 64 and int(row[key], 16) >= 0
        return header, rows

    header, initial = observe()
    assert header["coverage"]["state"] == "complete" and header["unmatched"] == 1
    assert len(initial) == 2 and {r["linkKind"] for r in initial} == {"regular", "hardLink"}
    assert len({r["objectToken"] for r in initial}) == 1
    original = initial[0]["objectToken"]
    artifact = hashlib.sha256(b"duo-artifact-v1\0" + entry["sha256"].encode()).hexdigest()
    assert all(r["observation"] == "matched" and r["artifactID"] == artifact for r in initial)
    tracked = dict(objects=[original], entries=[r["entryToken"] for r in initial],
                   priorRoot=header["coverage"]["rootToken"])
    unanchored = dict(objects=tracked["objects"], entries=tracked["entries"])
    first, present = observe(**unanchored)
    assert first["coverage"]["state"] == "complete" and present == initial
    assert {token("userBin", x) for x in (b"alias", b"renamed")} == set(tracked["entries"])
    _, isolated = observe(scopeSalt="f" * 64)
    assert all(r["objectToken"] != original and r["entryToken"] not in tracked["entries"] for r in isolated)

    moved = directory / "new"
    os.rename(directory / "renamed", moved)
    copy = directory / "copy"
    copy.write_bytes(moved.read_bytes())
    copy.chmod(0o755)
    (directory / "launcher").symlink_to("./new")
    (directory / "chain").symlink_to(directory / "launcher")
    header, rows = observe(**tracked)
    assert header["coverage"]["state"] == "complete" and header["unmatched"] == 1
    assert len([r for r in rows if r.get("objectToken") == original]) == 4
    assert [r for r in rows if r["observation"] == "missing"] == [
        dict(entryToken=token("userBin", b"renamed"), observation="missing")]
    assert len([r for r in rows if r.get("linkKind") == "symlink"]) == 2
    copied = next(r["objectToken"] for r in rows if r.get("entryToken") == token("userBin", b"copy"))
    assert copied != original
    os.replace(copy, moved)
    _, rows = observe(**tracked)
    assert len([r for r in rows if r.get("objectToken") == original]) == 1
    assert len([r for r in rows if r.get("objectToken") == copied]) == 3
    (directory / "alias").write_bytes(b"#!/bin/sh\nexit 1\n")
    _, rows = observe(**tracked)
    assert [r["observation"] for r in rows if r.get("objectToken") == original] == ["changed"]
    (directory / "alias").unlink()
    _, rows = observe(**tracked)
    assert dict(objectToken=original, observation="missing") in rows
    header, rows = observe(**unanchored)
    assert header["coverage"]["state"] == "partial" and "unavailable" in header["coverage"]["reasons"]
    assert rows and all(r["observation"] == "matched" for r in rows)
    header, rows = observe(**dict(tracked, priorRoot="1" * 64))
    assert header["coverage"]["state"] == "partial" and "rootChanged" in header["coverage"]["reasons"]
    assert not any(r["observation"] == "missing" for r in rows)

    for destination in ("../bin/new", "/bin/sh", "loop", "gone", "./new/"):
        problem = directory / "loop"
        problem.symlink_to(destination)
        header, rows = observe(**dict(tracked, entries=[token("userBin", b"loop")]))
        assert header["coverage"]["state"] == "partial" and not any(r["observation"] == "missing" for r in rows)
        assert any(r.get("entryToken") == token("userBin", b"loop")
                   and r["observation"] in ("outOfScope", "unavailable") for r in rows)
        problem.unlink()

    for invalid in [dict(request, scopeSalt="short"), dict(request, objects=["wrong"]),
                    dict(request, entries=[original, original]), dict(request, extra=1)]:
        run(command, json.dumps(invalid).encode() + b"\n" + raw, reject=True)
    run(command, raw, reject=True)
    run(command, json.dumps(request).encode() + b"\n" + raw + b"x", reject=True)
    run(["check", *command[1:]], raw, reject=True)
    directory.rename(home / "off")
    header, rows = observe(**tracked)
    assert header["coverage"]["state"] == "failed" and not rows
