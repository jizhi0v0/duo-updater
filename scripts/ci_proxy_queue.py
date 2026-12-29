"""Decide once on the proxy runner, before requesting any Namespace resources."""
from datetime import datetime
import json
import os
from pathlib import Path
import subprocess
import sys
import time


def app_queue():
    env = os.environ
    path = (f"repos/{env['GITHUB_REPOSITORY']}/actions/runs/{env['GITHUB_RUN_ID']}"
            f"/attempts/{env['GITHUB_RUN_ATTEMPT']}/jobs?per_page=100")
    jobs = json.loads(subprocess.check_output(["gh", "api", path], timeout=12))["jobs"]
    return next((job for job in jobs if job["name"] == "app" and "duo-mini-app" in job["labels"]), None)


def decide(read=app_queue, now=time.time, wait=time.sleep):
    # Only job-level state matters. A late proxy must not take work from an
    # already running App job. Check once on arrival and once at the deadline.
    try:
        job = read()
        if not job:
            # A failed-jobs rerun may omit the successful App job that
            # already handed off. Require an independent mini build then.
            return "fallback" if os.environ["GITHUB_RUN_ATTEMPT"] != "1" else "local"
        if job["status"] != "queued":
            return "local"
        created = datetime.fromisoformat(job["created_at"].replace("Z", "+00:00")).timestamp()
        remaining = created + 60 - now()
        if remaining > 0:
            wait(min(remaining, 60))
        # The first response could have crossed the deadline in transit.
        # Authorize only from a request started after the full wait.
        if now() < created + 60:
            return "local"
        latest = read()
        if latest and latest["id"] == job["id"] and latest["status"] == "queued":
            return "proxy"
        return "local"
    except (OSError, subprocess.SubprocessError, ValueError, KeyError, TypeError):
        print("::warning::Cannot confirm App queue time, keeping the build on mini.")
        return "fallback" if os.environ["GITHUB_RUN_ATTEMPT"] != "1" else "local"


def main(role):
    # Both runners share the mini user. Only the proxy writes the handoff.
    # Missing/evicted markers cost a duplicate build, never a missing check.
    env = os.environ
    folder = Path.home() / "Library/Caches/duo-ci-offload"
    marker = folder / f"{env['GITHUB_RUN_ID']}-{env['GITHUB_RUN_ATTEMPT']}"
    if role == "proxy":
        mode = decide()
        if mode == "proxy":
            folder.mkdir(mode=0o700, parents=True, exist_ok=True)
            marker.touch(exist_ok=False)
            print("App still queued after 60 seconds. Starting Namespace.")
        else:
            print("Keeping unsigned builds on the mini.")
    elif role == "app":
        try:
            marker.unlink()
            mode = "proxy"
        except FileNotFoundError:
            mode = "local"
    else:
        raise ValueError(role)
    with open(env["GITHUB_OUTPUT"], "a") as output:
        print(f"route={mode}", file=output)


if __name__ == "__main__":
    main(sys.argv[1])
