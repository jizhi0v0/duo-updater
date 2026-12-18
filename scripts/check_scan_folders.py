#!/usr/bin/env python3
"""Verify the scan-folder pilot independently of the prose real-machine check."""

import argparse
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile

# Start with the two ends of the Settings -> discovery contract, plus the
# pilot itself. Neither a branch prefix nor a prose opt-out exempts these.
OWNERS = {
    "App/Sources/Settings/FoldersSettingsPage.swift",
    "DuoUpdaterCore/Sources/DuoUpdaterCore/CLITools/CLIScanFolders.swift",
    ".github/workflows/real-machine.yml",
    "scripts/check_scan_folders.py",
}
PREFIX = "<!-- duo-scan-folders-v1 "
# Both lanes must be from one run of the same signed app and CLI. The protocol
# version identifies the mandatory interactions in scripts/scan-folders/.
RECEIPT = re.compile(
    r"(mac|vm) ([0-9a-f]{40}) ([0-9a-f]{32}) ([0-9a-f]{64}) ([0-9a-f]{64}) "
    r"(pass|fail) ((?:[0-9a-f]{2}){8,72})"
)


def verify(key, message, signature):
    # DER SubjectPublicKeyInfo for the supervisor's P-256 public key.
    # Only the repository configuration supplies it, never the PR body.
    with tempfile.TemporaryDirectory() as folder:
        root = Path(folder)
        public = root / "public.der"
        public.write_bytes(bytes.fromhex(key))
        data = root / "message"
        data.write_bytes(message)
        sig = root / "signature"
        sig.write_bytes(bytes.fromhex(signature))
        return subprocess.run([
            "openssl", "dgst", "-sha256", "-keyform", "DER", "-verify", str(public),
            "-signature", str(sig), str(data),
        ], capture_output=True).returncode == 0


def evaluate(repo, pr, head, body, key):
    lanes = {}
    pair = None
    for line in body.splitlines():
        line = line.strip()
        if not line.startswith("<!-- duo-scan-folders-"):
            continue
        if not line.startswith(PREFIX) or not line.endswith(" -->"):
            return False, "Malformed scan-folder receipt"
        payload = line[len(PREFIX):-4]
        match = RECEIPT.fullmatch(payload)
        if not match:
            return False, "Invalid scan-folder receipt fields"
        lane, sha, run, app, cli, outcome, signature = match.groups()
        if sha != head:
            return False, "Stale scan-folder result for " + lane
        if outcome != "pass":
            return False, "Failed scan-folder run on " + lane
        if lane in lanes or (pair and pair != (run, app, cli)):
            return False, "Duplicate lane or inconsistent run and builds"
        pair = run, app, cli
        message = f"duo-scan-folders-v1 {repo} {pr} {payload.rsplit(' ', 1)[0]}"
        lanes[lane] = message.encode(), signature
    missing = {"mac", "vm"} - lanes.keys()
    if missing:
        return False, "Missing scan-folder acceptance on " + ", ".join(sorted(missing))
    if not re.fullmatch(r"[0-9a-f]{182}", key):
        return False, "No trusted scan-folder public key configured"
    for lane, (message, signature) in lanes.items():
        if not verify(key, message, signature):
            return False, "Untrusted scan-folder receipt for " + lane
    return True, f"Verified Mac and VM scan-folder acceptance for {head}"


def gh(*args):
    return subprocess.check_output(["gh", "api", *args], text=True)


def check(repo, pr, head, key):
    path = f"repos/{repo}/pulls/{pr}"
    data = json.loads(gh(path))
    if data["head"]["sha"] != head:
        return False, "The pull request head changed"
    # JSON lines preserve spaces, tabs and newlines. Include the old side of
    # renames and fail closed on GitHub's 3,000-file limit or a concurrent push.
    rows = gh("--paginate", path + "/files", "--jq", ".[] | [.filename, .previous_filename] | @json")
    files = [json.loads(row) for row in rows.splitlines()]
    if len(files) != data["changed_files"] or gh(path, "--jq", ".head.sha").strip() != head:
        return False, "Incomplete or stale pull request file list"
    if not any(name in OWNERS or name.startswith("scripts/scan-folders/")
               for change in files for name in change if name):
        return True, "Outside the scan-folder pilot"
    return evaluate(repo, pr, head, data.get("body") or "", key)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--pr", type=int, required=True)
    parser.add_argument("--head", required=True)
    args = parser.parse_args()
    passed, reason = check(os.environ["GITHUB_REPOSITORY"], args.pr, args.head,
                           os.environ.get("DUO_SCAN_FOLDERS_PUBLIC_KEY", ""))
    print("PASS" if passed else "FAIL", reason)
    sys.exit(0 if passed else 1)
