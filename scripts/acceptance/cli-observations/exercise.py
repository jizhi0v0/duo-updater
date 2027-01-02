"""Runs inside an offline Linux container, once per supported architecture."""
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys


def digest(data):
    return hashlib.sha256(data).hexdigest()


def snapshot():
    def info(file):
        st = file.lstat()
        value = os.readlink(file) if file.is_symlink() else (
            digest(file.read_bytes()) if file.is_file() and os.access(file, os.R_OK) else None)
        attrs = {key: os.getxattr(file, key, follow_symlinks=False)
                 for key in os.listxattr(file, follow_symlinks=False)}
        return st.st_ino, st.st_mode, st.st_size, st.st_mtime_ns, st.st_ctime_ns, value, attrs
    return info(home), {path.relative_to(home): info(path) for path in home.rglob("*")}


def run(case, *args, data=b""):
    before = snapshot()
    wire = subprocess.check_output(["./duo", *args], input=data, timeout=15)
    if before != snapshot() or Path("executed").exists():
        raise RuntimeError(f"{case} changed the temporary home or executed a candidate")
    home_checks.append(case)
    return wire.decode()


def observe(number, **tracked):
    request = dict(scopeSalt="a" * 64, scanID=f"{number:064x}", entries=[], objects=[])
    request.update(tracked)
    wire = run(f"scan-{number}", *flags(4), data=json.dumps(request).encode() + b"\n" + catalog)
    if any(private in wire for private in ("private-", "/fixture", request["scopeSalt"], digest(public),
                                           digest(unknown), digest(binary), "d" * 64, "e" * 64)):
        raise RuntimeError("Private scan data escaped")
    return wire


def flags(schema):
    return ["list", "--source", "fingerprints", "--json", "--schema", str(schema),
            "--index-stdin", "current", digest(catalog)]


home = Path(os.environ["HOME"])
if home != Path.cwd():
    raise RuntimeError("Expected to run in the disposable home")
home_checks = []
length, size = map(int, sys.stdin.buffer.readline().split())
binary = sys.stdin.buffer.read(length)
public = sys.stdin.buffer.read(size)
catalog = sys.stdin.buffer.read()
Path("duo").write_bytes(binary)
Path("duo").chmod(0o500)
root = Path(".local/bin")
unknown = b"#!/bin/sh\ntouch /fixture/executed\n"
absent_parent = observe(13)
root.parent.mkdir()
absent_bin = observe(14)
root.mkdir()
root.chmod(0)
try:
    inaccessible = observe(15)
finally:
    root.chmod(0o700)
tool = root / "private-tool"
tool.write_bytes(public)
tool.chmod(0o500)
other = root / "private-unknown"
other.write_bytes(unknown)
other.chmod(0o500)
capabilities = run("capabilities", "capabilities", "--json")
legacy = run("legacy", *flags(3), data=catalog)
initial = observe(1)
outside = root / "private-outside"
outside.symlink_to("/fixture/duo")
partial = observe(11)
outside.unlink()
# The signed dual-platform fixture retains exactly r4's Linux entries
# under revision 5. Collect both protocols independently of the Mac encoder.
bundled = catalog
catalog = json.dumps(dict(json.loads(bundled), revision=5), sort_keys=True, separators=(",", ":")).encode() + b"\n"
revision5 = observe(10)
legacy5 = run("legacy5", *flags(3), data=catalog)
catalog = bundled
header, installed = map(json.loads, initial.splitlines())
tracked = dict(priorRoot=header["coverage"]["rootToken"], objects=[installed["objectToken"]],
               entries=[installed["entryToken"]])
# Exercise the same physical file against a catalog which has no
# reference for it, then restore the reference and edit the file in place.
original = json.loads(bundled)
sample_digest = digest(public)
omitted = [e for e in original["entries"] if e["sha256"] != sample_digest]
catalog = json.dumps(dict(original, revision=6, entries=omitted), sort_keys=True, separators=(",", ":")).encode() + b"\n"
unlisted = observe(40, **tracked)
choice = dict(selection=dict(token=installed["entryToken"], salt="d" * 64), objects=[])
choice_args = dict(priorRoot=tracked["priorRoot"], entries=tracked["entries"], bindings=choice)
unknown_choice = observe(41, **choice_args)
unlisted_catalog = catalog
catalog = json.dumps(dict(original, revision=7), sort_keys=True, separators=(",", ":")).encode() + b"\n"
restored = observe(42, **tracked)
known_choice = observe(43, **choice_args)
tool.chmod(0o700)
with tool.open("r+b") as stream:
    stream.seek(-1, 2)
    stream.write(bytes([public[-1] ^ 1]))
edited = observe(44, **tracked)
catalog = unlisted_catalog
edited_choice = observe(45, **choice_args)
tool.write_bytes(public)
tool.chmod(0o500)
catalog = bundled
moved = tool.rename(root / "private-moved")
hard = root / "private-hard"
os.link(moved, hard)
launcher = root / "private-launcher"
launcher.symlink_to(moved.name)
copy = root / "private-copy"
shutil.copy2(moved, copy)
links = observe(2, **tracked)
copies = observe(12)
moved.rename(tool)
hard.unlink()
launcher.unlink()
copy.replace(tool)
replaced = observe(3, **tracked)
tool.chmod(0o111)
denied = observe(4, **tracked)
tool.unlink()
missing = observe(5, **tracked)
previous = root.rename(root.with_name("previous"))
lost = observe(16, **tracked)
removed_empty = observe(17, priorRoot=tracked["priorRoot"])
root.mkdir()
fresh = root / "private-fresh"
fresh.write_bytes(public)
fresh.chmod(0o500)
changed_root = observe(6, **tracked)
unanchored = observe(7, objects=tracked["objects"], entries=tracked["entries"])
fresh.unlink()
root.rmdir()
previous.rename(root)


def binding(file, content, salt, start):
    # Chosen names, product and raw digest never enter the SSH payload.
    entry = digest(b"duo-cli-v1\0userBin\0" + b"a" * 64 + b"\0" + os.fsencode(file.name))
    selected = observe(start, entries=[entry], bindings=dict(selection=dict(token=entry, salt=salt), objects=[]))
    first, row = map(json.loads, selected.splitlines())
    obj = row["objectToken"]
    expected = digest(b"duo-bound-v1\0" + salt.encode() + b"\0" + digest(content).encode())
    if row["entryToken"] != entry or row["contentToken"] != expected:
        raise RuntimeError("Incorrect selection proof")
    request = dict(entries=[entry], objects=[obj], priorRoot=first["coverage"]["rootToken"],
                   bindings=dict(objects=[dict(token=obj, salt=salt)]))
    name = root / "private-new"
    file.rename(name)
    shutil.copy2(name, file)
    alias = root / "private-alias"
    alias.symlink_to(name.name)
    renamed = observe(start + 1, **request)
    file.unlink()
    alias.unlink()
    name.chmod(0o700)
    with name.open("ab") as stream:
        stream.write(b"#edit\n")
    changed = observe(start + 2, **request)
    shutil.copy2(name, file)
    file.replace(name)
    replaced = observe(start + 3, **request)
    name.unlink()
    return dict(selected=selected, renamed=renamed, changed=changed, replaced=replaced)


script = binding(other, unknown, "d" * 64, 20)
# Exercise the self-built ELF as an unknown file without executing this copy.
other.write_bytes(binary)
other.chmod(0o500)
compiled = binding(other, binary, "e" * 64, 30)
print(json.dumps(dict(digest=digest(binary), capabilities=capabilities, legacy=legacy, initial=initial, partial=partial,
                      links=links, copies=copies, replaced=replaced, denied=denied, missing=missing, homeChecks=home_checks,
                      changedRoot=changed_root, unanchored=unanchored, script=script, compiled=compiled,
                      legacy5=legacy5, revision5=revision5, absentParent=absent_parent, absentBin=absent_bin,
                      inaccessible=inaccessible, lost=lost, removedEmpty=removed_empty,
                      unlisted=unlisted, restored=restored, edited=edited,
                      unknownChoice=unknown_choice, editedChoice=edited_choice, knownChoice=known_choice)))
