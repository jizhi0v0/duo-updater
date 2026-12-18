#!/usr/bin/env python3
"""Run locally from a reviewed checkout. Never run unattended on pull requests."""

import argparse
import hashlib
import os
from pathlib import Path
import secrets
import shutil
import subprocess
import tempfile

from vm import Guest

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
REPO = "jizhi0v0/duo-updater"


def output(*args, **kwargs):
    return subprocess.check_output(args, **kwargs).decode().strip()


def build(scratch, revision):
    # A clean export excludes uncommitted changes, generated projects and old
    # build products. Both targets share the checked-in package resolution.
    source = scratch / "source"
    source.mkdir()
    archive = scratch / "source.tar"
    subprocess.run(["git", "-C", ROOT, "archive", "-o", archive, revision], check=True)
    subprocess.run(["tar", "-xf", archive, "-C", source], check=True)
    project = source / "App/DuoUpdater.xcodeproj"
    generator = output(source / "scripts/pinned-xcodegen.sh")
    subprocess.run([generator, "generate"], cwd=project.parent, check=True)
    pin = project / "project.xcworkspace/xcshareddata/swiftpm"
    pin.mkdir(parents=True, exist_ok=True)
    shutil.copyfile(project.parent / "Package.resolved", pin / "Package.resolved")
    derived = scratch / "derived"
    release = scratch / "release"
    release.mkdir()
    for scheme, product, name in [("DuoUpdater", "DuoUpdater.app", "DuoUpdater.app"), ("duo-cli", "duo-cli", "duo")]:
        subprocess.run(["xcodebuild", "-project", project, "-scheme", scheme, "-configuration", "Release",
                        "-derivedDataPath", derived, "-disableAutomaticPackageResolution", "-quiet", "build"],
                       cwd=source, check=True)
        src = derived / "Build/Products/Release" / product
        target = release / name
        subprocess.run(["ditto", src, target], check=True)
        subprocess.run([source / "scripts/verify-signature.sh", target], check=True, stdout=subprocess.DEVNULL)
        subprocess.run(["codesign", "--verify", "--deep", "--strict", target], check=True)
    return release


def hashes(release):
    return tuple(hashlib.sha256((release / name).read_bytes()).hexdigest()
                 for name in ("DuoUpdater.app/Contents/MacOS/DuoUpdater", "duo"))


def accept(args, scratch):
    if output("sysctl", "-n", "kern.hv_vmm_present") != "0":
        raise RuntimeError("Run the supervisor on the physical Mac")
    revision = output("git", "-C", ROOT, "rev-parse", "HEAD")
    if output("git", "-C", ROOT, "status", "--porcelain", "--", "scripts/scan-folders"):
        raise RuntimeError("Uncommitted acceptance code")

    def check_head():
        if output("gh", "api", f"repos/{REPO}/pulls/{args.pr}", "--jq", ".head.sha") != revision:
            raise RuntimeError("Checkout and PR head differ")

    check_head()
    print("Building", revision, flush=True)
    release = build(scratch, revision)
    app, cli = hashes(release)
    driver = scratch / "driver"
    tests = scratch / "source/scripts/scan-folders"
    subprocess.run(["xcrun", "swiftc", tests / "Interface.swift", tests / "main.swift", "-o", driver], check=True)
    # A single-use proof key. Only the supervisor needs the private part.
    private = subprocess.check_output(["openssl", "ecparam", "-name", "prime256v1", "-genkey", "-noout"])
    public = subprocess.check_output(["openssl", "pkey", "-pubout", "-outform", "DER"], input=private)
    print("DUO_SCAN_FOLDERS_PUBLIC_KEY=" + public.hex(), flush=True)
    run = secrets.token_hex(16)
    for lane in ("mac", "vm"):
        check_head()
        if lane == "mac":
            # The driver bounds its own waits and restores the real preference
            # on failure. A forced outer timeout would bypass its defers.
            subprocess.run([driver, release], check=True)
        else:
            Guest(args.vm, args.menu_x).run(release, app, cli)
        if hashes(release) != (app, cli):
            raise RuntimeError("Tested products changed")
        check_head()
        payload = f"{lane} {revision} {run} {app} {cli} pass"
        message = scratch / "message"
        message.write_text(f"duo-scan-folders-v1 {REPO} {args.pr} {payload}")
        signature = subprocess.check_output([
            "openssl", "dgst", "-sha256", "-sign", "/dev/stdin", message
        ], input=private)
        print(f"<!-- duo-scan-folders-v1 {payload} {signature.hex()} -->", flush=True)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--pr", required=True, type=int)
    parser.add_argument("--vm", required=True, help="running macOS VM in VMPal")
    parser.add_argument("--menu-x", required=True, type=int, help="test menu extra x at VMPal width 1280")
    options = parser.parse_args()
    if not os.environ.get("DUO_TEAM_ID"):
        parser.error("set DUO_TEAM_ID for the signed Release build")
    with tempfile.TemporaryDirectory(prefix="duo-scan-") as folder:
        accept(options, Path(folder))
