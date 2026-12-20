"""Collect short-lived evidence for the CI install sweep, never the nightly verifier."""
import datetime as dt
import json
import os
import re
import subprocess
from pathlib import Path

REPO = "jizhi0v0/duo-updater"
CORE = "DuoUpdaterCore/Sources/"
RECIPES = CORE + "DuoUpdaterCore/Recipes/"
BASELINE = "verify/baseline.json"


def issue(number):
    raw = subprocess.check_output(["gh", "api", f"repos/{REPO}/issues/{number}"], timeout=12)
    return json.loads(raw)


def evidence(entries, changed, now, lookup=issue):
    # A shared resolver change can affect every feed. A family edit affects
    # its own registrations, identified by AppRecipeIndex in the Swift test.
    families = set()
    for path in changed:
        if path.startswith(RECIPES) and path.endswith(".swift"):
            family = path[len(RECIPES):-6]
            if "/" in family or family in {"AppRecipeIndex", "AppRecipeSet"}:
                return {}
            families.add(family)
        elif path.startswith(CORE) or path in {BASELINE, "DuoUpdaterCore/Package.swift", "DuoUpdaterCore/Package.resolved"}:
            return {}

    reports = {}
    for key, entry in entries.items():
        if not key.startswith("vendor:") or entry.get("closedAt"):
            continue
        signature = entry.get("lastSignature", "")
        number = entry.get("issueNumber")
        if (not re.fullmatch(r"httpStatus4[0-9]{2}", signature) or signature == "httpStatus429"
                or type(number) is not int or number <= 0 or not entry.get("consecutiveActionable")):
            continue
        try:
            good = dt.datetime.strptime(entry["lastGoodAt"], "%Y-%m-%dT%H:%M:%SZ").replace(tzinfo=dt.timezone.utc)
        except (ValueError, TypeError, KeyError):
            continue
        if not dt.timedelta() <= now - good < dt.timedelta(days=5):
            continue
        try:
            report = lookup(number)
        except (OSError, ValueError, subprocess.SubprocessError):
            print(f"Could not verify vendor issue #{number}. No exemption for this report.")
            continue
        if (isinstance(report, dict) and type(report.get("number")) is int and report["number"] == number
                and report.get("state") == "open" and "pull_request" not in report
                and isinstance(report.get("labels"), list)
                and any(isinstance(label, dict) and label.get("name") == "recipe-broken" for label in report["labels"])
                and isinstance(report.get("body"), str)
                and report["body"].startswith(f"<!-- duo-verify-id: {key} -->\n")):
            reports[key] = dict(issue=number, status=int(signature[-3:]), lastGood=good.timestamp())
    return dict(reports=reports, changedFamilies=sorted(families)) if reports else {}


def collect():
    if os.environ.get("GITHUB_REPOSITORY") != REPO:
        return {}
    event = json.loads(Path(os.environ["GITHUB_EVENT_PATH"]).read_text())
    kind = os.environ["GITHUB_EVENT_NAME"]
    if kind == "pull_request":
        base = event["pull_request"]["base"]["sha"]
    elif kind == "push" and os.environ["GITHUB_REF"] == "refs/heads/main":
        base = event["before"]
    else:
        return {}

    def git(*args):
        return subprocess.check_output(["git", *args]).decode()

    # PR jobs check out GitHub's merge commit. With depth two we can verify
    # its actual base and the complete tree diff without the files API cap.
    if git("rev-parse", "HEAD").strip() != os.environ["GITHUB_SHA"] or git("rev-parse", "HEAD^1").strip() != base:
        return {}
    changed = git("diff", "--no-renames", "--name-only", "-z", base, "HEAD").split("\0")
    entries = json.loads(git("show", base + ":" + BASELINE))["entries"]
    return evidence(entries, changed, dt.datetime.now(dt.timezone.utc))


if __name__ == "__main__":
    try:
        data = collect()
    except (OSError, ValueError, KeyError, TypeError, subprocess.SubprocessError):
        print("No verified vendor issue evidence. Keep the normal failure policy.")
        data = {}
    with open(os.environ["GITHUB_OUTPUT"], "a") as output:
        print("evidence=" + (json.dumps(data, separators=(",", ":")) if data else ""), file=output)
