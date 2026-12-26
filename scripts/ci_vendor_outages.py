"""Collect short-lived evidence for the CI install sweep, never the nightly verifier."""
from collections import Counter
import datetime as dt
import json
import os
import re
import subprocess
from pathlib import Path

REPO = "jizhi0v0/duo-updater"
CORE = "DuoUpdaterCore/Sources/"
RECIPES = CORE + "DuoUpdaterCore/Recipes/"
INDEX = RECIPES + "AppRecipeIndex.swift"
BASELINE = "verify/baseline.json"
INDEX_SHAPE = re.compile(
    r"\A(.*?public\s+static\s+let\s+all:\s*\[AppRecipeSet\]\s*=\s*\[\n)"
    r"(.*?)"
    r"(\n[ \t]*\]\n[ \t]*\}\s*)\Z",
    re.DOTALL,
)
INDEX_ENTRY = re.compile(r"^[ \t]+([A-Za-z_][A-Za-z0-9_]*)\.set,[ \t]*$")
ENUM_DECL = re.compile(r"^(?:public\s+|internal\s+)?enum\s+([A-Za-z_][A-Za-z0-9_]*)\s*\{", re.MULTILINE)


TRACKER = "jizhi0v0/duo-updater-nightly"


def tracker_owner(report):
    return (isinstance(report, dict)
            and report.get("repository_url") == f"https://api.github.com/repos/{TRACKER}"
            and isinstance(report.get("user"), dict)
            and report["user"].get("login") == "jizhi0v0")


def tracker_entries(entries):
    # Reports now live in a different number space. Only associate an open
    # maintainer report with an exact marker. Never reuse a product issue ID.
    active = {}
    raw = subprocess.check_output(["gh", "api", f"repos/{TRACKER}/issues?state=open&labels=recipe-broken&per_page=100",
                                   "--paginate", "--slurp"], timeout=20)
    for page in json.loads(raw):
        for row in page:
            if (not tracker_owner(row) or "pull_request" in row
                    or not isinstance(row.get("body"), str) or type(row.get("number")) is not int):
                continue
            marker = re.match(r"<!-- duo-verify-id: (vendor:[^\s]+) -->\r?\n", row.get("body") or "")
            if marker and marker[1] in entries:
                key = marker[1]
                active[key] = dict(entries[key], issueNumber=row["number"], closedAt=None)
    return active


def issue(number):
    raw = subprocess.check_output(["gh", "api", f"repos/{TRACKER}/issues/{number}"], timeout=12)
    report = json.loads(raw)
    if not tracker_owner(report):
        return None
    return report


def _parse_index(text):
    if not isinstance(text, str):
        return None
    match = INDEX_SHAPE.fullmatch(text)
    if not match:
        return None
    symbols = []
    for line in match.group(2).splitlines():
        entry = INDEX_ENTRY.fullmatch(line)
        if not entry:
            return None
        symbols.append(entry.group(1))
    return match.group(1), Counter(symbols), match.group(3)


def _index_edit_matches_families(families, read_blob):
    if read_blob is None:
        return False
    base = _parse_index(read_blob("base", INDEX))
    head = _parse_index(read_blob("head", INDEX))
    if base is None or head is None or base[0] != head[0] or base[2] != head[2]:
        return False
    touched = {sym for sym in set(base[1]) | set(head[1]) if base[1][sym] != head[1][sym]}
    if not touched:
        return True
    declared = set()
    for family in families:
        path = f"{RECIPES}{family}.swift"
        for ref in ("base", "head"):
            text = read_blob(ref, path)
            if isinstance(text, str):
                declared.update(ENUM_DECL.findall(text))
    return touched.issubset(declared)


def evidence(entries, changed, now, lookup=issue, read_blob=None):
    # A shared resolver change can affect every feed. A family edit affects
    # its own registrations, identified by AppRecipeIndex in the Swift test.
    # Pure registration edits in AppRecipeIndex.swift that only add/remove
    # entries declared by the changed family files stay scoped to those families.
    families = set()
    index_changed = False
    for path in changed:
        if path == INDEX:
            index_changed = True
        elif path.startswith(RECIPES) and path.endswith(".swift"):
            family = path[len(RECIPES):-6]
            if "/" in family or family == "AppRecipeSet":
                return {}
            families.add(family)
        elif path.startswith(CORE) or path in {BASELINE, "DuoUpdaterCore/Package.swift", "DuoUpdaterCore/Package.resolved"}:
            return {}
    if index_changed and not _index_edit_matches_families(families, read_blob):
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
    def read_blob(ref, path):
        commit = base if ref == "base" else "HEAD"
        try:
            listing = git("ls-tree", commit, "--", path)
            if not listing.startswith("100644 blob "):
                return None
            return git("show", f"{commit}:{path}")
        except (subprocess.SubprocessError, UnicodeDecodeError):
            return None

    changed = git("diff", "--no-renames", "--name-only", "-z", base, "HEAD").split("\0")
    entries = json.loads(git("show", base + ":" + BASELINE))["entries"]
    return evidence(tracker_entries(entries), changed, dt.datetime.now(dt.timezone.utc), read_blob=read_blob)


if __name__ == "__main__":
    try:
        data = collect()
    except (OSError, ValueError, KeyError, TypeError, subprocess.SubprocessError):
        print("No verified vendor issue evidence. Keep the normal failure policy.")
        data = {}
    with open(os.environ["GITHUB_OUTPUT"], "a") as output:
        print("evidence=" + (json.dumps(data, separators=(",", ":")) if data else ""), file=output)
