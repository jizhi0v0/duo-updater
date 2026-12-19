#!/usr/bin/env python3
"""Verify the scan-folder pilot independently of the prose real-machine check."""

import argparse
import base64
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile

# Editing the gate itself must exercise the whole contract, even if a PR
# changes the list of product paths. The base checkout supplies the minimum.
GATE_PATHS = {
    ".github/workflows/real-machine.yml",
    "scripts/check_scan_folders.py",
    "scripts/test_check_scan_folders.py",
}
MAPPING = Path(__file__).parent / "scan-folders/TEST_MAPPING"
LANES = ("mac", "vm")
MISSING = "Missing scan-folder acceptance on mac, vm"
PROTOCOL = "duo-scan-folders-v2"
PREFIX = f"<!-- {PROTOCOL} "
CASE = r"[a-z][a-z0-9-]{0,47}"
RECEIPT = re.compile(
    r"(mac|vm) ([0-9a-f]{40}) ([0-9a-f]{32}) ([0-9a-f]{64}) ([0-9a-f]{64}) "
    rf"({CASE}) (pass|fail) ((?:[0-9a-f]{{2}}){{8,72}})"
)


def read_mapping(path):
    data = json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(data, dict) or set(data) != {"paths", "presubmit"}:
        raise ValueError("Expected paths and presubmit in the scan-folder TEST_MAPPING")
    for name, items in data.items():
        if (not isinstance(items, list) or not items
                or not all(isinstance(s, str) and s.strip() for s in items)
                or len(set(items)) != len(items)):
            raise ValueError(f"Invalid or duplicate {name} in the scan-folder TEST_MAPPING")
    if any(not re.fullmatch(CASE, case) for case in data["presubmit"]):
        raise ValueError("Invalid scan-folder scenario name")
    return set(data["paths"]), set(data["presubmit"])


def plan(candidate=None):
    paths, cases = read_mapping(MAPPING)
    if candidate is None:
        return paths, cases
    proposed_paths, proposed_cases = read_mapping(candidate)
    if not paths <= proposed_paths or not cases <= proposed_cases:
        raise ValueError("The PR removes a required scan-folder path or scenario")
    return proposed_paths, proposed_cases


def missing_cases(cases, observed):
    gaps = []
    for lane in LANES:
        absent = sorted(case for case in cases if (lane, case) not in observed)
        if absent:
            gaps.append(f"{lane}: {', '.join(absent)}")
    return "Missing scan-folder scenarios — " + " | ".join(gaps) if gaps else ""


def verify(key, message, signature):
    # DER SubjectPublicKeyInfo for the supervisor's P-256 public key.
    # Only an owner-authored commit status supplies it, never the PR body.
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


def evaluate(repo, pr, head, body, owner, statuses, cases):
    observed = {}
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
        lane, sha, run, app, cli, case, outcome, signature = match.groups()
        if case not in cases:
            return False, "Unknown scan-folder scenario " + case
        if sha != head:
            return False, "Stale scan-folder result for " + lane
        if outcome != "pass":
            return False, f"Failed scan-folder scenario {lane}: {case}"
        if (lane, case) in observed:
            return False, f"Duplicate scan-folder scenario {lane}: {case}"
        if pair and pair != (run, app, cli):
            return False, "Inconsistent scan-folder run or builds"
        pair = run, app, cli
        message = f"{PROTOCOL} {repo} {pr} {payload.rsplit(' ', 1)[0]}"
        observed[lane, case] = message.encode(), signature
    if not observed:
        return False, MISSING
    # GitHub returns statuses newest first. A new attempt revokes the
    # previous pair before any build or interaction can fail. Never skip
    # an untrusted or failed status to find an earlier passing one.
    context = f"duo/scan-folders/pr-{pr}"
    latest = [s for s in statuses() if s["context"].casefold() == context][:2]
    if len(latest) < 2 or not owner or any((s["creator"] or {}).get("id") != owner for s in latest):
        return False, "Missing trusted scan-folder attempt"
    result, start = latest
    if start["state"] != "pending" or pair[0] != f"{start['id']:032x}":
        return False, "Scan-folder results are from another attempt"
    match = re.fullmatch(r"Mac \+ VM ([A-Za-z0-9+/]{122}==)", start["description"] or "")
    if not match:
        return False, "Missing trusted scan-folder public key"
    key = base64.b64decode(match[1], validate=True).hex()
    for (lane, case), (message, signature) in observed.items():
        if not verify(key, message, signature):
            return False, f"Untrusted scan-folder receipt for {lane}: {case}"
    # A failed omission drill still yields valid signatures for the checks
    # that ran. Diagnose the exact gaps, independently of the overall status.
    missing = missing_cases(cases, observed)
    if missing:
        return False, missing
    if result["state"] != "success" or result["description"] != f"Passed Mac + VM attempt {start['id']}":
        return False, "Latest scan-folder attempt has not passed"
    return True, f"Verified {len(cases)} scan-folder scenarios on each of Mac and VM for {head}"


def gh(*args):
    return subprocess.check_output(["gh", "api", *args], text=True)


def check(repo, pr, head, candidate=None):
    paths, cases = plan(candidate)
    path = f"repos/{repo}/pulls/{pr}"
    data = json.loads(gh(path))
    if data["head"]["sha"] != head:
        return False, "The pull request head changed"
    # JSON lines preserve spaces, tabs and newlines. Include the old side of
    # renames and fail closed on a truncated list or a concurrent push.
    rows = gh("--paginate", path + "/files", "--jq", ".[] | [.filename, .previous_filename] | @json")
    files = [json.loads(row) for row in rows.split("\n") if row]
    if len(files) != data["changed_files"] or gh(path, "--jq", ".head.sha").strip() != head:
        return False, "Incomplete or stale pull request file list"
    if not any(name in paths or name in GATE_PATHS or name.startswith("scripts/scan-folders/")
               for change in files for name in change if name):
        return True, "Outside the scan-folder pilot"
    def statuses():
        rows = gh("--paginate", f"repos/{repo}/commits/{head}/statuses", "--jq", ".[] | @json")
        return [json.loads(row) for row in rows.split("\n") if row]

    return evaluate(repo, pr, head, data.get("body") or "", data["base"]["repo"]["owner"]["id"], statuses, cases)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--pr", type=int, required=True)
    parser.add_argument("--head", required=True)
    parser.add_argument("--candidate-mapping", type=Path)
    args = parser.parse_args()
    passed, reason = check(os.environ["GITHUB_REPOSITORY"], args.pr, args.head, args.candidate_mapping)
    print("PASS" if passed else "FAIL", reason)
    if not passed and (reason == MISSING or reason.startswith("Missing scan-folder scenarios")):
        # Distinguish the intended negative control from a network error
        # or a broken verifier in this same step.
        print("::error title=Scan-folder acceptance::" + reason)
    sys.exit(0 if passed else 1)
