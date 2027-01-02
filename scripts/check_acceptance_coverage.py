#!/usr/bin/env python3
"""Read committed manifests as data. Do not run the PR's build or probes here."""

import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import runpy
import subprocess
import sys

PRODUCT = ("App/Sources/", "App/Shared/", "App/Helper/", "App/Resources/", "App/LinuxCLI/",
           "CLI/Sources/", "DuoUpdaterCore/Sources/")
MANIFESTS = {"App/Info.plist", "App/project.yml", "App/Package.resolved", "CLI/Package.swift",
             "CLI/Package.resolved", "DuoUpdaterCore/Package.swift", "DuoUpdaterCore/Package.resolved"}
VERSIONED_MANIFEST = re.compile(r"(?:CLI|DuoUpdaterCore)/Package@swift-[0-9]+(?:\.[0-9]+){0,2}\.swift")
ROOT = "scripts/acceptance/"
SCAN = "scripts/scan-folders/"
XCODE_DRIVER = "scripts/acceptance-xcode.sh"
XCODE_SUITES = {"blood-runtime", "brew-guidance", "deskport-guidance", "manual-guidance", "remote-counts"}
DEFAULT_CATALOG = "App/Resources/Localizable.xcstrings"
CATALOG_CHECKS = {"scripts/check_localizable_keys.py", "scripts/test_check_localizable_keys.py",
                  "scripts/check_localizable_specifiers.py", "scripts/test_check_localizable_specifiers.py",
                  "scripts/verify-localizations.sh"}
POLICY = {
    *CATALOG_CHECKS,
    "scripts/acceptance_flow.py", "scripts/test_acceptance_flow.py",
    ".github/workflows/acceptance-coverage.yml", ".github/workflows/real-machine.yml",
    ".github/workflows/adversarial-review.yml", "scripts/check_acceptance_coverage.py",
    "scripts/test_check_acceptance_coverage.py", "scripts/acceptance.py", "scripts/test_acceptance_runner.py",
    "scripts/check_real_machine_record.py", "scripts/check_adversarial_review.py",
    "scripts/test_check_real_machine_record.py", "scripts/test_check_adversarial_review.py",
    "scripts/verify-signature.sh", "scripts/self_changelog.py",
    "scripts/check_scan_folders.py", "scripts/test_check_scan_folders.py",
}
ID = re.compile(r"[a-z][a-z0-9-]{0,47}")
LANES = ("mac", "vm")
PREFIX = "<!-- duo-acceptance-v1 "


def json_text(value):
    return json.dumps(value, sort_keys=True, separators=(",", ":"), ensure_ascii=True)


def digest(value):
    return hashlib.sha256(json_text(value).encode()).hexdigest()


def unique(items):
    result = dict(items)
    if len(result) != len(items):
        raise ValueError("Duplicate field")
    return result


class Tree:
    """Only read regular blobs, including when a PR changes a file to a link."""

    def __init__(self, repo, ref):
        self.repo = repo
        self.sha = self.git("rev-parse", "--verify", ref + "^{commit}").strip()
        self.blobs = {}
        for row in self.git("ls-tree", "-rz", self.sha, "--", ROOT, SCAN, XCODE_DRIVER).split("\0"):
            if not row:
                continue
            meta, name = row.split("\t", 1)
            mode, _, oid = meta.split()
            if guide(name):
                continue
            if mode not in ("100644", "100755"):
                raise ValueError("Acceptance inputs must be regular files")
            self.blobs[name] = oid

    def raw(self, *args):
        return subprocess.check_output(["git", "-C", self.repo, *args])

    def git(self, *args):
        return self.raw(*args).decode()

    def files(self):
        # Read tree entries even in the sparse CI checkout. An exact filename
        # can trigger a suite later. A directory or misspelling never will.
        return {row.split("\t", 1)[1] for row in self.git("ls-tree", "-rz", self.sha).split("\0")
                if row and row.split(" ", 2)[1] == "blob"}

    def suites(self, mappings):
        result = {}
        for file, oid in self.blobs.items():
            if file != SCAN + "TEST_MAPPING" and not re.fullmatch(ROOT + r"[^/]+/TEST_MAPPING", file):
                continue
            suite = "scan-folders" if file == SCAN + "TEST_MAPPING" else file.split("/")[-2]
            folder = SCAN if suite == "scan-folders" else ROOT + suite + "/"
            if not ID.fullmatch(suite) or file != folder + "TEST_MAPPING":
                raise ValueError("Invalid suite directory: " + file)
            key = (self.repo, oid)
            if key not in mappings:
                mappings[key] = self.git("cat-file", "blob", oid)
            data = json.loads(mappings[key], object_pairs_hook=unique)
            if not isinstance(data, dict) or data.keys() != {"paths", "presubmit"}:
                raise ValueError("Expected paths and presubmit in " + file)
            for key, values in data.items():
                if (not isinstance(values, list) or not values or
                        not all(isinstance(v, str) and v for v in values) or len(values) != len(set(values))):
                    raise ValueError("Invalid or duplicate " + key + " in " + file)
            if not all(ID.fullmatch(case) for case in data["presubmit"]):
                raise ValueError("Invalid scenario name in " + file)
            if not all(product(path) for path in data["paths"]):
                raise ValueError("Expected shipped file paths in " + file)
            if suite != "scan-folders" and folder + "build.sh" not in self.blobs:
                raise ValueError("Missing " + folder + "build.sh")
            result[suite] = data
        return result


def product(path):
    # Cargo supports additional targets and assets embedded outside src/.
    if path.startswith("LinuxCLI/"):
        return not (path.startswith(("LinuxCLI/tests/", "LinuxCLI/docs/")) or
                    path == "LinuxCLI/.gitignore" or re.fullmatch(r"LinuxCLI/[^/]+\.md", path))
    return path in MANIFESTS or path.startswith(PRODUCT) or bool(VERSIONED_MANIFEST.fullmatch(path))


def guide(path):
    # A directory of samples can contain its own README as an input.
    return path == ROOT + "README.md" or bool(re.fullmatch(r"scripts/acceptance/[^/]+/README\.md", path))


def paths(rows, total):
    # The API includes only the first 3000 files. Both sides of a rename count.
    names = [row.get("filename") for row in rows]
    if (not rows or len(rows) >= 3000 or len(rows) != total or len(set(names)) != total
            or not all(isinstance(name, str) and name for name in names)):
        raise ValueError("Incomplete pull request file list")
    for row in rows:
        if row.get("status") == "renamed" and not (
                isinstance(row.get("previous_filename"), str) and row["previous_filename"]):
            raise ValueError("Missing original path for rename")
    return sorted({name for row in rows for name in (row["filename"], row.get("previous_filename")) if name})


PROJECT = "App/project.yml"
ENGLISH = "CHANGELOG.md"
RELEASE_PAIR = re.compile(
    r'^        MARKETING_VERSION: "([^"\r\n]*)"\n'
    r'        CURRENT_PROJECT_VERSION: "([^"\r\n]*)"$', re.M)


def release_metadata(base, head, changed):
    """Only grant the short path for a synchronized stable bump and new notes."""
    if PROJECT not in changed or any(
            path not in {PROJECT, ENGLISH} and not re.fullmatch(r"changelog/[^/]+\.md", path)
            for path in changed):
        return False
    locales = {p for p in base.git("ls-tree", "-z", "--name-only", base.sha, "--", "changelog/").split("\0")
               if p.endswith(".md")}
    notes = locales | {ENGLISH}
    if not locales or set(changed) != notes | {PROJECT}:
        return False

    def read(tree, path):
        entry = tree.git("ls-tree", "-z", tree.sha, "--", path)
        if not entry.startswith("100644 blob "):
            return None
        return tree.git("show", tree.sha + ":" + path)

    before, after = read(base, PROJECT), read(head, PROJECT)
    # Each match contributes two captures. Compare every intervening byte.
    if not before or not after or RELEASE_PAIR.split(before)[::3] != RELEASE_PAIR.split(after)[::3]:
        return False
    # Classify the whole diff before reporting errors in individual locales.
    # A draft change, history edit or paired release needs normal review.
    parser = runpy.run_path(str(Path(__file__).with_name("self_changelog.py")))
    sections = {}
    for path in sorted(notes):
        previous, current = read(base, path), read(head, path)
        if not previous or not current:
            return False
        # Find the first version in the original coordinate space. SOURCE
        # matches a single line, so the extra blank line for CRLF is harmless
        # and the offset still slices the untouched prefix and history.
        first = parser["SOURCE"].search(previous.replace("\r", "\n"))
        if not first:
            return False
        prefix, history = previous[:first.start()], previous[first.start():]
        if not current.startswith(prefix) or not current.endswith(history):
            return False
        # Compare history byte-for-byte above, then use universal newlines
        # like Path.read_text in the publisher for parsing release headings.
        inserted = current[len(prefix):-len(history)].replace("\r\n", "\n").replace("\r", "\n")
        if re.search(r"^## \[Unreleased\][ \t]*$", inserted, re.M):
            return False
        sections[path] = previous, prefix.replace("\r", "\n"), inserted

    old, new = RELEASE_PAIR.findall(before), RELEASE_PAIR.findall(after)
    if len(old) != 2 or len(set(old)) != 1 or len(new) != 2 or len(set(new)) != 1:
        raise ValueError("App and helper must have matching release versions and builds")
    # Compare both targets before routing synchronized beta builds to
    # normal review. A single beta target is an inconsistent release.
    stable_version = r"(?:0|[1-9][0-9]*)(?:\.(?:0|[1-9][0-9]*)){2}"
    for number, counter in (old[0], new[0]):
        if not re.fullmatch(stable_version + r"(?:-beta\.[1-9][0-9]*)?", number) or not re.fullmatch(r"[1-9][0-9]*", counter):
            raise ValueError("Invalid release version or build")
    if any("-beta." in number for number, _ in (old[0], new[0])):
        return False
    version, build = new[0]
    if (tuple(map(int, version.split("."))) <= tuple(map(int, old[0][0].split(".")))
            or int(build) <= int(old[0][1])):
        raise ValueError("Release version and build must both increase")

    mixed = False
    stable = r"[0-9]+\.[0-9]+\.[0-9]+"
    for path, (previous, prefix, inserted) in sections.items():
        headings = parser["SOURCE"].findall(inserted)
        history_versions = parser["SOURCE"].findall(previous.replace("\r\n", "\n").replace("\r", "\n"))
        if len(headings) != len(set(headings)) or set(headings).intersection(history_versions):
            raise ValueError("Expected a new release without duplicate headings in " + path)
        if version not in headings:
            raise ValueError("Release heading does not match the project in " + path)
        if any(not re.fullmatch(stable + r"(?:-beta\.[1-9][0-9]*)?", v) for v in headings):
            raise ValueError("Expected one new release or a valid beta in " + path)
        if any("-beta." in v for v in headings):
            mixed = True
        # An appended draft has text before the new release heading.
        if re.search(r"^## \[Unreleased\][ \t]*$", prefix, re.M) and not parser["SOURCE"].match(inserted):
            mixed = True
    if mixed:
        return False

    layout = None
    for path, (_, _, inserted) in sections.items():
        heading = parser["SOURCE"].match(inserted)
        if not heading or heading[1] != version:
            raise ValueError("Release heading does not match the project in " + path)
        body = inserted[heading.end():]
        if not body.endswith("\n") or parser["SOURCE"].search(body):
            raise ValueError("Expected one new release in " + path)
        groups = parser["check_notes"](body.strip(), locale="en" if path == ENGLISH else Path(path).stem)
        if layout is not None and groups != layout:
            raise ValueError("Release note structure differs from English in " + path)
        layout = groups
    return True


def suite_split(old, new, head, touched, shipped, policy):
    """A dedicated migration may partition one general suite into two."""
    for suite, previous in old.items():
        if suite not in new or not set(previous["paths"]).issubset(new[suite]["paths"]):
            raise ValueError("PR removes a required suite or path from " + suite)
    missing = {suite: sorted(set(data["presubmit"]).difference(new[suite]["presubmit"]))
               for suite, data in old.items()}
    sources = [suite for suite, cases in missing.items() if cases]
    if not sources:
        return None
    destinations = new.keys() - old.keys()
    if (len(sources) != 1 or len(destinations) != 1 or shipped or policy
            or "scan-folders" in sources or "scan-folders" in destinations):
        raise ValueError("PR removes required scenarios outside a dedicated suite split")
    source, target = sources[0], next(iter(destinations))
    marker = ROOT + target + "/SPLIT_FROM"
    if (touched != {source, target} or marker not in head.blobs
            or head.git("cat-file", "blob", head.blobs[marker]) != source + "\n"
            or not set(missing[source]).issubset(new[target]["presubmit"])
            or not set(old[source]["paths"]).intersection(new[target]["paths"])):
        raise ValueError("PR removes required scenarios without a matching split from " + source)
    return dict(source=source, target=target, moved=missing[source])


def translated_unit(unit):
    return (isinstance(unit, dict) and unit.get("state") == "translated"
            and isinstance(unit.get("value"), str) and bool(unit["value"].strip()))


def catalog_languages(tree, path):
    """A named table isolates keys, but its language directories affect the whole bundle."""
    entry = tree.git("--literal-pathspecs", "ls-tree", "-z", tree.sha, "--", path)
    if not entry:
        return None
    if not entry.startswith("100644 blob "):
        raise ValueError("Expected a regular string catalog: " + path)

    def invalid_number(value):
        raise ValueError("Invalid JSON number in " + path)

    data = json.loads(tree.git("cat-file", "blob", tree.sha + ":" + path),
                      object_pairs_hook=unique, parse_constant=invalid_number)
    if (not isinstance(data, dict) or data.keys() != {"sourceLanguage", "version", "strings"}
            or data["version"] != "1.0" or not isinstance(data["sourceLanguage"], str)
            or not isinstance(data["strings"], dict) or not data["strings"]):
        return None
    languages = set()
    for item in data["strings"].values():
        if (not isinstance(item, dict) or item.keys() - {"localizations", "comment", "extractionState"}
                or not isinstance(item.get("localizations"), dict) or not item["localizations"]):
            return None
        for language, value in item["localizations"].items():
            if not isinstance(value, dict) or value.keys() != {"stringUnit"}:
                return None
            unit = value["stringUnit"]
            if not translated_unit(unit) or unit.keys() != {"state", "value"}:
                return None
            languages.add(language)
    return data["sourceLanguage"], languages


def plan(base, head, changed):
    if release_metadata(base, head, changed):
        print("Validated release versions, builds and localized notes", file=sys.stderr)
        return None
    shipped = {path for path in changed if product(path)}
    touched = set()
    for name in changed:
        if name == XCODE_DRIVER:
            touched.update(XCODE_SUITES)
        if name.startswith(SCAN) or name in {"scripts/check_scan_folders.py", "scripts/test_check_scan_folders.py",
                                            ".github/workflows/real-machine.yml"}:
            touched.add("scan-folders")
        if name.startswith(ROOT) and not guide(name):
            suite = name[len(ROOT):].split("/")[0]
            if suite == "scan-folders":
                raise ValueError("The scan-folders suite belongs in " + SCAN)
            touched.add(suite)
    policy = sorted(POLICY.intersection(changed))
    if not shipped and not touched and not policy:
        return None

    # Reuse immutable mapping bytes within this comparison only. Each tree
    # still checks its own paths, file modes and required build scripts.
    mappings = {}
    old, new = base.suites(mappings), head.suites(mappings)
    split = suite_split(old, new, head, touched, shipped, policy)
    # Preserve all direct triggers. New, removed or structurally changed
    # tables also exercise the suites that rely on the shared language set.
    for path in sorted(shipped - {DEFAULT_CATALOG}):
        if path.startswith("App/Resources/") and path.endswith(".xcstrings"):
            before, after = catalog_languages(base, path), catalog_languages(head, path)
            if not before or before != after:
                touched.update(name for name, data in new.items() if DEFAULT_CATALOG in data["paths"])
    # Deletions and renames may register a path for its last use. Once
    # registered, preserve that requirement even after the file is gone.
    introduced = {path for suite, data in new.items() for path in data["paths"]
                  if path not in old.get(suite, {}).get("paths", ())}
    if introduced:
        absent = introduced.difference(base.files(), head.files())
        if absent:
            raise ValueError("Expected committed file paths in TEST_MAPPING: " + ", ".join(sorted(absent)))
    unmatched = shipped.difference(*(data["paths"] for data in new.values()))
    if unmatched:
        raise ValueError("No TEST_MAPPING for " + ", ".join(sorted(unmatched)))
    if touched.difference(new):
        raise ValueError("Missing TEST_MAPPING in " + ", ".join(sorted(touched.difference(new))))
    suites, added = {}, []
    for suite, data in sorted(new.items()):
        if suite in touched or shipped.intersection(data["paths"]):
            suites[suite] = sorted(data["presubmit"])
            known = old.get(suite, {}).get("presubmit", [])
            added.extend(suite + "/" + case for case in suites[suite] if case not in known)
    # The same head can expose a different diff when a PR changes targets.
    result = dict(base=base.sha, head=head.sha, files=sorted(shipped), policy=policy, suites=suites, added=added)
    if split:
        result["split"] = split
    return result


def gh(*args):
    return subprocess.check_output(["gh", "api", *args], text=True).strip()


def prose():
    # Explicit file path keeps Python's isolated mode and the trusted base.
    return runpy.run_path(str(Path(__file__).with_name("check_real_machine_record.py")))


def intent(data):
    # Evidence is appended later. Only the stated goal belongs to the reviewed
    # input, not the mutable test transcript.
    parser = prose()
    sections = []
    active = False
    for line, fenced in parser["_lines_outside_fences"](data.get("body") or ""):
        heading = None if fenced else parser["HEADING"].match(line)
        if heading:
            active = heading.groups() == ("##", "Intent")
            if active:
                sections.append([])
        elif active and (fenced or not parser["is_receipt"](line)):
            sections[-1].append(line)
    if len(sections) != 1 or not "\n".join(sections[0]).strip():
        raise ValueError("Describe the requested outcome in one ## Intent section")
    return data["title"] + "\n" + "\n".join(sections[0]).strip()


def revision(data):
    return dict(base=data["base"]["sha"], target=data["base"]["ref"],
                head=data["head"]["sha"], intent=digest(intent(data)))


def request(repo, pr, expected):
    url = f"repos/{repo}/pulls/{pr}"
    data = json.loads(gh(url))
    if data["head"]["sha"] != expected or data["state"] != "open":
        raise ValueError("PR closed or head changed")
    rows = gh("--paginate", url + "/files", "--jq", ".[] | {filename,previous_filename,status} | @json")
    changed = paths([json.loads(row) for row in rows.split("\n") if row], data["changed_files"])
    after = json.loads(gh(url))
    if (after["head"]["sha"] != expected or after["base"]["sha"] != data["base"]["sha"]
            or after["base"]["ref"] != data["base"]["ref"]
            or any(data[k] != after[k] for k in ("state", "title", "body", "changed_files"))):
        raise ValueError("Comparison changed during file enumeration")
    return data, changed


def statuses(repo, head):
    lines = gh("--paginate", f"repos/{repo}/commits/{head}/statuses", "--jq",
               ".[] | {context,state,description,owner:.creator.id,id} | @json")
    return [json.loads(line) for line in lines.split("\n") if line]


def context(pr, stage):
    return f"duo/acceptance/{pr}/{stage}"


def latest(records, pr, stage):
    # Never search past a newer pending, failed or unrelated author's attempt.
    return next((s for s in records if s["context"].casefold() == context(pr, stage)), None)


def expected(plan):
    # The existing required real-machine workflow verifies the UI pilot's own
    # event sequence and signature format. Require the same review for it.
    return {s: cases for s, cases in plan["suites"].items() if s != "scan-folders"}


def review_stamp(repo, pr, plan):
    return "Reviewed " + digest([repo, pr, plan])


def revalidation_stamp(repo, pr, plan):
    return "Revalidated " + digest([repo, pr, plan])


def override_stamp(repo, pr, plan):
    return "Owner-approved " + digest([repo, pr, plan])


def review_accepted(record, owner, repo, pr, plan):
    accepted = {review_stamp(repo, pr, plan), revalidation_stamp(repo, pr, plan)}
    if not plan.get("split"):
        accepted.add(override_stamp(repo, pr, plan))
    return bool(owner and record and record["owner"] == owner and record["state"] == "success"
                and record["description"] in accepted)


def acceptance_stamp(repo, pr, plan, evidence):
    return "Passed " + digest([repo, pr, plan, evidence])


def require_reusable_plan(plan, review, repo, pr):
    if (review["description"] != revalidation_stamp(repo, pr, plan)
            or plan.get("policy") or plan.get("split") or "scan-folders" in plan["suites"]):
        raise ValueError("Reuse requires a revalidated general suite plan")


def validate(plan, evidence):
    fields = {"head", "attempt", "results"}
    if isinstance(evidence, dict) and "source" in evidence:
        fields.add("source")
        source = evidence["source"]
        if (not isinstance(source, dict) or source.keys() != {"head", "attempt"}
                or not isinstance(source["head"], str) or not re.fullmatch("[a-f0-9]{40}", source["head"])
                or source["head"] == plan["head"] or type(source["attempt"]) is not int or source["attempt"] < 1):
            raise ValueError("Invalid acceptance source")
    if not isinstance(evidence, dict) or evidence.keys() != fields:
        raise ValueError("Invalid acceptance evidence")
    if evidence["head"] != plan["head"]:
        raise ValueError("Stale acceptance evidence")
    if type(evidence["attempt"]) is not int or evidence["attempt"] < 1:
        raise ValueError("Invalid attempt")
    results = evidence["results"]
    required = expected(plan)
    if not isinstance(results, dict) or results.keys() != required.keys():
        raise ValueError("Require exactly these suites: " + ", ".join(required))
    gaps = []
    for suite, cases in required.items():
        result = results[suite]
        if not isinstance(result, dict) or result.keys() != {"artifact", *LANES}:
            raise ValueError("Expected artifact, mac and vm for " + suite)
        if not isinstance(result["artifact"], str) or not re.fullmatch("[0-9a-f]{64}", result["artifact"]):
            raise ValueError("Invalid artifact for " + suite)
        for lane in LANES:
            observed = result[lane]
            if not isinstance(observed, list) or not all(isinstance(c, str) for c in observed):
                raise ValueError("Invalid observations for " + suite)
            if len(set(observed)) != len(observed) or set(observed).difference(cases):
                raise ValueError(f"Duplicate or unknown scenario on {lane} for {suite}")
            missing = sorted(set(cases).difference(observed))
            if missing:
                gaps.append(f"{lane} {suite}: " + ", ".join(missing))
    if gaps:
        raise ValueError("Missing scenarios — " + " | ".join(gaps))


def verified_evidence(plan, repo, pr, owner, records, body):
    if plan is None:
        return None
    review = latest(records, pr, "review")
    if not review_accepted(review, owner, repo, pr, plan):
        raise ValueError("Missing current independent acceptance review for " + digest(plan))
    general = expected(plan)
    line = None
    parser = prose()
    if general:
        lines = [line.strip() for line in parser["markdown_lines"](body)
                 if line.strip().startswith("<!-- duo-acceptance-")]
        if len(lines) != 1 or not lines[0].startswith(PREFIX) or not lines[0].endswith(" -->"):
            raise ValueError("Expected one Mac and VM acceptance record")
        line = lines[0]
    if plan["files"] or general:
        sections = parser["record_sections"](body, required_line=line)
        if not any(dated and results for _, dated, results, _ in sections):
            raise ValueError("A product change needs a dated real-machine result")
    if not general:
        return None
    evidence = json.loads(line[len(PREFIX):-4], object_pairs_hook=unique)
    validate(plan, evidence)
    runs = [s for s in records if s["context"].casefold() == context(pr, "run")]
    if (len(runs) < 2 or any(s["owner"] != owner for s in runs[:2]) or
            runs[1]["state"] != "pending" or runs[1]["id"] != evidence["attempt"] or
            runs[0]["state"] != "success" or runs[0]["description"] != acceptance_stamp(repo, pr, plan, evidence)):
        raise ValueError("Unconfirmed Mac and VM results for this PR, build and attempt")
    if "source" in evidence:
        require_reusable_plan(plan, review, repo, pr)
        if len(runs) != 2:
            raise ValueError("Carried observations require scope revalidation and a first attempt")
    return evidence


def verify(plan, repo, pr, owner, records, body):
    evidence = verified_evidence(plan, repo, pr, owner, records, body)
    if plan is None:
        return "No additional acceptance records required"
    if evidence is None:
        return "Scope reviewed. Scan-folder UI results, where applicable, are required by real-machine."
    if "source" in evidence:
        return f"Verified equivalent Mac and VM results from {evidence['source']['head']}"
    return f"Reviewed and verified {sum(map(len, expected(plan).values()))} scenarios each on Mac and VM"


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--pr", type=int, required=True)
    parser.add_argument("--base", required=True)
    parser.add_argument("--head", required=True)
    args = parser.parse_args()
    repo = os.environ["GITHUB_REPOSITORY"]
    base, head = Tree("baseline", "HEAD"), Tree("candidate", "HEAD")
    if base.sha != args.base or head.sha != args.head:
        raise ValueError("Checkouts differ from the pull request")
    data, files = request(repo, args.pr, args.head)
    if data["base"]["sha"] != base.sha:
        raise ValueError("Base changed. Recheck the PR at the current comparison.")
    scope = plan(base, head, files)
    if scope:
        scope.update(revision(data))
    print(json_text(scope))
    history = statuses(repo, head.sha) if scope else []
    print("PASS", verify(scope, repo, args.pr, data["base"]["repo"]["owner"]["id"], history, data.get("body") or ""))


if __name__ == "__main__":
    try:
        main()
    except ValueError as error:
        print("FAIL", str(error).replace("\n", " "))
        sys.exit(1)
