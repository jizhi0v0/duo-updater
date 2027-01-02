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
            fields = {"objectToken", "entryToken", "observation", "linkKind", "artifactID"}
            if "bindings" in info:
                fields.add("contentToken")
            assert set(row) <= fields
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
    saved = directory.parent.rename(home / "saved")
    for missing_parent in (True, False):
        if not missing_parent:
            directory.parent.mkdir()
        for args in ({}, dict(priorRoot=tracked["priorRoot"])):
            absent, rows = observe(**args)
            assert absent["coverage"] == dict(scope="userBin", state="complete", reasons=[])
            assert not rows and absent["unmatched"] == 0
        for args in (tracked, dict(objects=[original]), dict(entries=tracked["entries"])):
            unavailable, rows = observe(**args)
            assert unavailable["coverage"] == dict(scope="userBin", state="failed", reasons=["rootUnavailable"])
            assert not rows
    directory.symlink_to(saved / "bin")
    refused, rows = observe()
    assert refused["coverage"]["state"] == "failed" and not rows
    directory.unlink()
    directory.parent.rmdir()
    saved.rename(directory.parent)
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

    def bind(label, salt, **updates):
        key = token("userBin", label.encode())
        args = dict(entries=[key], bindings=dict(selection=dict(token=key, salt=salt), objects=[]))
        head, items = observe(**args, **updates)
        return head, next((r for r in items if r.get("entryToken") == key), None)

    # Select one unknown executable. No product, name, unsalted hash or
    # proof of an unrelated file may be returned. Never run the candidate.
    salt = "5" * 64
    script = directory / "command"
    source = b"#!/bin/sh\n: > executed\n"
    script.write_bytes(source)
    script.chmod(0o755)
    head, selected = bind("command", salt)
    assert selected["observation"] == "changed" and head["coverage"]["state"] == "complete"
    digest = hashlib.sha256(source).hexdigest()
    proof = hashlib.sha256(b"duo-bound-v1\0" + salt.encode() + b"\0" + digest.encode()).hexdigest()
    assert selected["contentToken"] == proof and digest not in str(selected) and salt not in str(selected)
    assert bind("command", "6" * 64)[1]["contentToken"] != proof
    assert "contentToken" not in bind("new", salt)[1]  # Verified product wins.
    assert bind("command", salt, priorRoot="1" * 64)[1] is None
    first, result = bind("unknown", salt)
    assert result is None and first["coverage"]["state"] == "partial"
    assert "unavailable" in first["coverage"]["reasons"]
    anchored, result = bind("unknown", salt, priorRoot=head["coverage"]["rootToken"])
    assert anchored["coverage"]["state"] == "complete"
    assert result == dict(entryToken=token("userBin", b"unknown"), observation="missing")
    obj = selected["objectToken"]
    checked = dict(objects=[obj], entries=[selected["entryToken"]], priorRoot=head["coverage"]["rootToken"],
                   bindings=dict(objects=[dict(token=obj, salt=salt)]))
    current = script.rename(directory / "moved-command")
    os.link(current, script)
    launcher = directory / "run-command"
    launcher.symlink_to(current.name)
    extra = directory / "extra-copy"
    extra.write_bytes(source)
    extra.chmod(0o755)
    _, report = observe(**checked)
    assert {r["linkKind"] for r in report if r.get("objectToken") == obj} == {"regular", "hardLink", "symlink"}
    assert [r["contentToken"] for r in report if "contentToken" in r] == [proof] * 3
    assert all(r.get("entryToken") != token("userBin", b"extra-copy") for r in report)
    current.write_bytes(source + b"\n")
    _, edited = observe(**checked)
    previous = {r["entryToken"] for r in report if r.get("objectToken") == obj}
    changed = [r for r in edited if r.get("objectToken") == obj]
    assert {r["entryToken"] for r in changed} == previous
    assert all(r["contentToken"] != proof for r in changed)
    launcher.unlink()
    script.unlink()
    current.unlink()
    extra.replace(script)
    _, replaced = observe(**checked)
    assert dict(observation="missing", objectToken=obj) in replaced
    assert not any("contentToken" in r for r in replaced)
    assert bind("command", salt)[1]["objectToken"] != obj
    link = directory / "outside"
    link.symlink_to("/bin/sh")
    rejected = bind("outside", salt)[1]
    assert rejected["observation"] == "outOfScope" and "contentToken" not in rejected
    link.unlink()
    for bindings in [dict(objects=[dict(token=obj, salt=salt)]),
                     dict(objects=[], selection=dict(token=obj, salt=salt)),
                     dict(objects=[], selection=dict(token=selected["entryToken"], salt="short"))]:
        invalid = dict(request, entries=[selected["entryToken"]], bindings=bindings)
        run(command, json.dumps(invalid).encode() + b"\n" + raw, reject=True)
    selection = dict(objects=[], selection=dict(token=selected["entryToken"], salt=salt))
    for objects, entries in [([obj], [selected["entryToken"]]), ([], [selected["entryToken"], "a" * 64])]:
        mixed = dict(request, entries=entries, objects=objects, bindings=selection)
        run(command, json.dumps(mixed).encode() + b"\n" + raw, reject=True)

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
