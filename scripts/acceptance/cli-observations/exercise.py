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
        return st.st_ino, st.st_mode, st.st_size, st.st_mtime_ns, st.st_ctime_ns, value, os.listxattr(file, follow_symlinks=False)
    return info(root), {path.name: info(path) for path in root.iterdir()}


def run(*args, data=b""):
    before = snapshot()
    wire = subprocess.check_output(["./duo", *args], input=data, timeout=15)
    if before != snapshot() or Path("executed").exists():
        raise RuntimeError("The scan changed the fixture")
    return wire.decode()


def observe(number, **tracked):
    request = dict(scopeSalt="a" * 64, scanID=f"{number:064x}", entries=[], objects=[])
    request.update(tracked)
    wire = run(*flags(4), data=json.dumps(request).encode() + b"\n" + catalog)
    if any(private in wire for private in ("private-", "/fixture", request["scopeSalt"], digest(public), digest(unknown))):
        raise RuntimeError("Private scan data escaped")
    return wire


def flags(schema):
    return ["list", "--source", "fingerprints", "--json", "--schema", str(schema),
            "--index-stdin", "current", digest(catalog)]


length, size = map(int, sys.stdin.buffer.readline().split())
binary = sys.stdin.buffer.read(length)
public = sys.stdin.buffer.read(size)
catalog = sys.stdin.buffer.read()
Path("duo").write_bytes(binary)
Path("duo").chmod(0o500)
root = Path(".local/bin")
root.mkdir(parents=True)
tool = root / "private-tool"
tool.write_bytes(public)
tool.chmod(0o500)
unknown = b"#!/bin/sh\ntouch /fixture/executed\n"
other = root / "private-unknown"
other.write_bytes(unknown)
other.chmod(0o500)
capabilities = run("capabilities", "--json")
legacy = run(*flags(3), data=catalog)
initial = observe(1)
outside = root / "private-outside"
outside.symlink_to("/fixture/duo")
partial = observe(11)
outside.unlink()
header, installed = map(json.loads, initial.splitlines())
tracked = dict(priorRoot=header["coverage"]["rootToken"], objects=[installed["objectToken"]],
               entries=[installed["entryToken"]])
moved = tool.rename(root / "private-moved")
hard = root / "private-hard"
os.link(moved, hard)
launcher = root / "private-launcher"
launcher.symlink_to(moved.name)
copy = root / "private-copy"
shutil.copy2(moved, copy)
links = observe(2, **tracked)
moved.rename(tool)
hard.unlink()
launcher.unlink()
copy.replace(tool)
replaced = observe(3, **tracked)
tool.chmod(0o111)
denied = observe(4, **tracked)
tool.unlink()
missing = observe(5, **tracked)
print(json.dumps(dict(digest=digest(binary), capabilities=capabilities, legacy=legacy, initial=initial, partial=partial,
                      links=links, replaced=replaced, denied=denied, missing=missing)))
