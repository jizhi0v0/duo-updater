#!/usr/bin/env python3
"""Run locally from a reviewed checkout. Never run unattended on pull requests."""

import argparse
import base64
from contextlib import contextmanager
import hashlib
import json
import os
from pathlib import Path
import shutil
import signal
import subprocess
import sys
import tempfile

from vm import Guest, wait_for

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
sys.path.insert(0, str(HERE.parent))
import check_scan_folders as gate

REPO = "jizhi0v0/duo-updater"
GATE = "Require signed Mac and VM results for scan folders"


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
    if output("git", "-C", ROOT, "status", "--porcelain", "--", "scripts/scan-folders",
              "scripts/check_scan_folders.py"):
        raise RuntimeError("Uncommitted acceptance code")

    def check_head():
        if output("gh", "api", f"repos/{REPO}/pulls/{args.pr}", "--jq", ".head.sha") != revision:
            raise RuntimeError("Checkout and PR head differ")

    check_head()
    if output("gh", "api", "user", "--jq", ".login") != REPO.split("/")[0]:
        raise RuntimeError("The owner of this personal repository must supervise the run")
    # Start only on a blocked revision. Starting another run on a green
    # revision would leave the required check green until its next rerun.
    # GitHub leaves check_run.pull_requests empty for fork branches.
    # The workflow's run-name includes the PR number even for forks.
    checks = (f"repos/{REPO}/actions/workflows/real-machine.yml/runs"
              f"?event=pull_request&head_sha={revision}&per_page=100")
    latest = (f'.workflow_runs | map(select(.display_title == "Real-machine record for PR #{args.pr}"))'
              ' | max_by(.run_number) | .id')

    def latest_job():
        run = output("gh", "api", checks, "--jq", latest)
        if not run.isdecimal():
            return None, None
        job, conclusion, failed = json.loads(output(
            "gh", "api", f"repos/{REPO}/actions/runs/{run}/jobs?filter=latest",
            "--jq", '.jobs | map(select(.name == "real-machine")) | max_by(.id)'
                    ' | [.id, .conclusion, [.steps[]? | select(.conclusion == "failure") | .name]]'
        ))
        if conclusion == "failure":
            if failed != [GATE]:
                raise RuntimeError("The job failed outside the scan-folder check")
            annotation = output("gh", "api", f"repos/{REPO}/check-runs/{job}/annotations",
                                "--jq", '.[] | select(.title == "Scan-folder acceptance") | .message')
            if annotation != gate.MISSING:
                raise RuntimeError("Missing evidence of the negative control. Remove both receipts and rerun")
        return job, conclusion

    job, outcome = latest_job()
    if outcome != "failure":
        raise RuntimeError("Remove old receipts and wait for real-machine to fail before testing")
    # A PR edit can restore a green check while a rerun is being queued.
    # A commit status alone cannot invalidate that check. Never start over
    # on a revision for which valid receipts could already exist.
    context = f"duo/scan-folders/pr-{args.pr}"
    history = output("gh", "api", "--paginate", f"repos/{REPO}/commits/{revision}/statuses",
                     "--jq", f'.[] | select((.context | ascii_downcase) == "{context}") | .state')
    if "success" in history.splitlines() or history.splitlines()[:1] == ["pending"]:
        raise RuntimeError("This head already passed or has an active attempt. Use a new revision to start over")

    def publish(state, description):
        return output(
            "gh", "api", f"repos/{REPO}/statuses/{revision}", "--jq", ".id",
            "-f", f"context={context}", "-f", f"state={state}",
            "-f", f"description={description}", "-f", f"target_url=https://github.com/{REPO}/pull/{args.pr}"
        )

    # GitHub issues an immutable ID for this attempt. Register the single-use
    # public key before any build or test. Only the supervisor needs the private part.
    private = subprocess.check_output(["openssl", "ecparam", "-name", "prime256v1", "-genkey", "-noout"])
    public = subprocess.check_output(["openssl", "pkey", "-pubout", "-outform", "DER"], input=private)
    attempt = publish("pending", "Mac + VM " + base64.b64encode(public).decode("ascii"))
    try:
        # Check that the live required job actually blocks this attempt
        # before beginning either acceptance lane.
        output("gh", "api", "--silent", "--method", "POST", f"repos/{REPO}/actions/jobs/{job}/rerun")

        def blocked():
            current, result = latest_job()
            return current is not None and current > job and result == "failure"

        wait_for("a blocked real-machine rerun", blocked, timeout=180, interval=5)
        check_head()
        exercise(args, scratch, revision, f"{int(attempt):032x}", check_head, private)
        if args.negative_control:
            raise RuntimeError("Omission drill unexpectedly completed every check")
    except BaseException:
        publish("failure", "Incomplete Mac or VM acceptance")
        raise
    publish("success", "Passed Mac + VM attempt " + attempt)


@contextmanager
def finish_lane():
    # Both drivers use the app's real preference domain. Defer cancellation
    # until the current lane has quit its test app and restored preferences.
    interrupted = False

    def cancel(signum, frame):
        nonlocal interrupted
        interrupted = True

    previous = {sig: signal.signal(sig, cancel) for sig in (signal.SIGINT, signal.SIGTERM, signal.SIGHUP)}
    try:
        yield
    finally:
        for sig, handler in previous.items():
            signal.signal(sig, handler)
    if interrupted:
        raise KeyboardInterrupt


def run_mac(driver, release, negative_control=False):
    command = [driver, release]
    if negative_control:
        command.append("--negative-control")
    with finish_lane():
        result = subprocess.run(command, start_new_session=True, text=True, stdout=subprocess.PIPE)
    print(result.stdout, end="", flush=True)
    result.check_returncode()
    return [line[5:] for line in result.stdout.splitlines() if line.startswith("CASE ")]


def receipts(args, scratch, revision, run, app, cli, private, observed):
    # Sign only individual assertions returned by the drivers. Even a driver
    # exiting zero cannot supply evidence for a scenario it never reported.
    for lane, case in sorted(observed):
        payload = f"{lane} {revision} {run} {app} {cli} {case} pass"
        message = scratch / "message"
        message.write_text(f"{gate.PROTOCOL} {REPO} {args.pr} {payload}")
        signature = subprocess.check_output([
            "openssl", "dgst", "-sha256", "-sign", "/dev/stdin", message
        ], input=private)
        print(f"{gate.PREFIX}{payload} {signature.hex()} -->", flush=True)


def exercise(args, scratch, revision, run, check_head, private):
    print("Building", revision, flush=True)
    release = build(scratch, revision)
    app, cli = hashes(release)
    driver = scratch / "driver"
    tests = scratch / "source/scripts/scan-folders"
    _, cases = gate.plan(tests / "TEST_MAPPING")
    subprocess.run(["xcrun", "swiftc", tests / "Interface.swift", tests / "main.swift", "-o", driver], check=True)
    observed = set()
    for lane in gate.LANES:
        check_head()
        if lane == "mac":
            completed = run_mac(driver, release, args.negative_control)
        else:
            with finish_lane():
                completed = Guest(args.vm, args.menu_x).run(release, app, cli, args.negative_control)
        for case in completed:
            if case not in cases or (lane, case) in observed:
                raise RuntimeError(f"Unexpected or repeated {lane} observation: {case}")
            observed.add((lane, case))
        print(f"{lane} completed {len(completed)}/{len(cases)}: {', '.join(completed)}", flush=True)
        if hashes(release) != (app, cli):
            raise RuntimeError("Tested products changed")
        check_head()
    receipts(args, scratch, revision, run, app, cli, private, observed)
    missing = gate.missing_cases(cases, observed)
    if missing:
        raise SystemExit(missing)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--pr", required=True, type=int)
    parser.add_argument("--vm", required=True, help="running macOS VM in VMPal")
    parser.add_argument("--menu-x", required=True, type=int, help="test menu extra x at VMPal width 1280")
    parser.add_argument("--negative-control", action="store_true",
                        help="Deliberately skip two different checks per machine. Always fails.")
    options = parser.parse_args()
    if not os.environ.get("DUO_TEAM_ID"):
        parser.error("set DUO_TEAM_ID for the signed Release build")
    with tempfile.TemporaryDirectory(prefix="duo-scan-") as folder:
        accept(options, Path(folder))
