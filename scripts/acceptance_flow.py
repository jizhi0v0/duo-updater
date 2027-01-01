#!/usr/bin/env python3
"""Private planning for concurrent worktrees. Never publish or attest to evidence."""
import argparse
from contextlib import contextmanager
import fcntl
import json
import math
import os
from pathlib import Path
import statistics
import subprocess
import sys
import tempfile
import time

import acceptance
import check_acceptance_coverage as gate

REPO = "jizhi0v0/duo-updater"
STATE = Path.home() / ".local/state/duo-updater"
FIELDS = ("entry", "positive", "negative", "preserve", "mac", "vm")
UI = ("during_refresh", "after_refresh", "restart")
KINDS = ("code", "preflight", "carry")
EVENTS = ("build", "mac", "vm", "ci-success", "ci-cancelled", "ci-failure",
          "tool-retry", "revalidate", "reuse", "missing-mapping", "pause", "diagnosis", "dispute")


def compare(base, head):
    return sorted(set(head.git("diff", "--name-only", "--no-renames", "-z",
                               base.sha + "..." + head.sha, "--").split("\0")) - {""})


def check(base, head, observations=None, ui=False):
    changed = compare(base, head)
    if not changed:
        raise ValueError("No committed change to check")
    plan = gate.plan(base, head, changed)
    result = dict(base=base.sha, head=head.sha, changed=changed, plan=plan,
                  behind=head.git("merge-base", base.sha, head.sha).strip() != base.sha)
    if not plan or not plan["suites"]:
        return result
    required = FIELDS + (UI if ui or any(p.startswith("App/Sources/") for p in changed) else ())
    cases = {s + "/" + c for s, names in plan["suites"].items() for c in names}
    result["observation_template"] = {field: [] for field in required}
    result["scan_folder_driver"] = "scan-folders" in plan["suites"]
    result["observations_checked"] = False
    if observations is not None:
        if not isinstance(observations, dict):
            raise ValueError("Expected an observation map")
        for field in set(required) | observations.keys():
            values = observations.get(field)
            if (field not in FIELDS + UI or not isinstance(values, list) or not values
                    or any(not isinstance(v, str) or v not in cases for v in values)):
                raise ValueError("Supply registered suite/case entries for " + field)
        for lane in gate.LANES:
            if set(observations[lane]) != cases:
                raise ValueError("Missing planned cases for " + lane)
        result["observations_checked"] = True
    return result


@contextmanager
def ledger(review_key=None):
    directory = STATE / "flow"
    directory.mkdir(mode=0o700, parents=True, exist_ok=True)
    file = directory / "pilot.json"
    # Keep the per-PR lock until after the atomic replace. The supervisor
    # reads the committed ledger while holding that same lock.
    if review_key:
        review_dir = STATE / "scope-reviews" / REPO / review_key
        review_dir.mkdir(parents=True, exist_ok=True)
        with (review_dir / "lock").open("a") as review_lock:
            fcntl.flock(review_lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
            with ledger() as data:
                yield data
        return
    with (directory / "lock").open("a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        data = json.loads(file.read_text(), object_pairs_hook=gate.unique) if file.exists() else {}
        yield data
        with tempfile.TemporaryDirectory(dir=directory) as scratch:
            tmp = Path(scratch) / "state"
            tmp.write_text(gate.json_text(data))
            tmp.replace(file)


def current(pr):
    return json.loads(gate.gh(f"repos/{REPO}/pulls/{pr}"))


def candidate(pr, parents):
    head = gate.Tree(Path.cwd(), "HEAD")
    data, changed = gate.request(REPO, pr, head.sha)
    if data["draft"] or pr in parents:
        raise ValueError("Draft or self-dependent candidate")
    if any(not current(parent).get("merged") for parent in parents):
        raise ValueError("Wait for predecessor PRs to merge")
    rev = gate.revision(data)
    base = gate.Tree(Path.cwd(), rev["base"])
    if head.git("merge-base", base.sha, head.sha).strip() != base.sha:
        raise ValueError("Integrate the target before entering final acceptance")
    if compare(base, head) != sorted(changed):
        raise ValueError("Local and remote changes differ")
    plan = gate.plan(base, head, changed)
    return dict(**rev, files=changed, parents=sorted(set(parents)), dual=bool(plan and plan["suites"]),
                requires_scope=bool(plan))


def enqueue(rows, key, snapshot, now):
    row = rows.setdefault(key, dict(created=now, events=[], revisions=[], status="paused"))
    if row["status"] == "active":
        if row["revisions"][-1] != snapshot:
            raise ValueError("Pause the active candidate before replacing it")
        return
    if row["status"] == "merged":
        raise ValueError("Already merged")
    if not row["revisions"] or row["revisions"][-1] != snapshot:
        row["revisions"].append(snapshot)
    if row["status"] != "queued":
        row.update(status="queued", queued=now)


def queue(rows, key):
    rev = rows[key]["revisions"][-1]
    peers = [(k, r) for k, r in rows.items() if r["status"] in ("queued", "active")
             and r["revisions"][-1]["target"] == rev["target"]]
    peers.sort(key=lambda pair: (pair[1]["status"] != "active", pair[1]["queued"], pair[0]))
    return {k: sorted(set(rev["files"]) & set(r["revisions"][-1]["files"])) for k, r in peers}


def claim(rows, key, snapshot, now):
    row = rows[key]
    if row["status"] != "queued" or row["revisions"][-1] != snapshot:
        raise ValueError("Requeue the current comparison")
    if next(iter(queue(rows, key))) != key:
        raise ValueError("Another candidate goes first on this target")
    row["status"] = "active"
    row["events"].append(dict(kind="queue", time=now, seconds=now-row["queued"], head=snapshot["head"]))


def scope(pr):
    directory = STATE / "scope-reviews" / REPO / str(pr)
    return acceptance.read_rounds(directory)


def context(key, row, head):
    """Export only prior comparisons of the same goal, for inspection before both reviews."""
    rev = row["revisions"][-1]
    if head.sha != rev["head"]:
        raise ValueError("Requeue this comparison before preparing review context")

    def previous(r):
        return (r.get("target") == rev["target"] and r.get("intent") == rev["intent"]
                and (r.get("head"), r.get("base")) != (rev["head"], rev["base"]))

    reviews = [{k: e[k] for k in ("kind", "round", "base", "head", "note", "causes") if k in e}
               for e in row["events"] if e["kind"] in ("code", "preflight") and previous(e)]
    records = [r for r in scope(key) if previous(r) and r.get("attempt") and not r.get("pending")]
    result = dict(head=head.sha, base=rev["base"], prior=reviews,
                  evidence=acceptance.review_context(records, rev, head))
    if reviews or records:
        old = max(reviews + records, key=lambda entry: entry["round"])
        if old["base"] == rev["base"]:
            result["repair_diff"] = head.raw("diff", "--no-ext-diff", "--no-textconv", "--no-renames",
                                             old["head"], head.sha).decode(errors="backslashreplace")
        else:
            result["baseline_paths"] = head.git("diff", "--name-status", "--no-renames", old["base"], rev["base"])
            result["combined_paths"] = head.git("diff", "--name-status", "--no-renames", old["head"], head.sha)
    return result


def summary(key, row):
    records = scope(key)
    rounds = [e["round"] for e in row["events"] if e["kind"] in KINDS]
    used = max([0, *rounds, *(r["round"] for r in records)])
    return dict(status=row["status"], used=used, remaining=None,
                scope=records, revisions=row["revisions"], events=row["events"])


def report(rows):
    cohort = sorted(((k, r) for k, r in rows.items() if any(v["dual"] for v in r["revisions"])),
                    key=lambda item: item[1]["created"])[:20]
    samples = {}
    result = dict(prs={}, merged=0, third_round=0, first_rejected=0, missing_mapping=0, after_approval=0, events={})
    for key, row in cohort:
        info = summary(key, row)
        result["prs"][key] = info["status"]
        result["third_round"] += info["used"] >= 3
        result["missing_mapping"] += any(e["kind"] == "missing-mapping" for e in info["events"])
        decisions = [(r["round"], r["approved"]) for r in info["scope"]
                     if "approved" in r and r.get("head")]
        decisions += [(e["round"], e["result"] == "approved") for e in info["events"] if e["kind"] in ("code", "preflight")]
        result["first_rejected"] += (1, False) in decisions
        result["after_approval"] += any(approved and number < info["used"] for number, approved in decisions)
        if row["status"] == "merged":
            result["merged"] += 1
            samples.setdefault("cycle", []).append(row["finished"]-row["created"])
        for event in info["events"]:
            kind = event["kind"]
            result["events"][kind] = result["events"].get(kind, 0) + 1
            if "seconds" in event:
                samples.setdefault(kind, []).append(event["seconds"])
    result["seconds"] = {k: dict(n=len(v), median=statistics.median(v),
                                 p90=sorted(v)[math.ceil(.9*len(v))-1]) for k, v in samples.items()}
    def percent(count, total):
        return round(100 * count / total, 1) if total else None
    events = result["events"]
    result["percent"] = {k: percent(result[k], len(cohort)) for k in
                         ("third_round", "first_rejected", "missing_mapping", "after_approval")}
    result["percent"]["ci_cancelled"] = percent(events.get("ci-cancelled", 0),
                                                 sum(v for k, v in events.items() if k.startswith("ci-")))
    return result


def timings(key, row, journal):
    """Import timings only. Never read a receipt or synthesize approval."""
    entries = [json.loads(line) for line in journal.read_text().splitlines()]
    rev = row["revisions"][-1]
    if not entries or entries[0]["phase"] != "reviewed" or entries[-1]["phase"] not in ("published", "stopped"):
        raise ValueError("Expected a completed or stopped staged journal")
    attempt = entries[0]["attempt"]
    if not attempt or any(e.get("attempt") == attempt for e in row["events"]):
        raise ValueError("Missing or duplicate attempt")
    start = previous = entries[0]["time"]
    kind = "build"
    durations = {}
    for item in entries:
        now = item["time"]
        if (not math.isfinite(now) or now < previous or item["attempt"] != attempt or str(item["pr"]) != key
                or item["head"] != rev["head"] or item["base"] != rev["base"]):
            raise ValueError("Mixed or stale journal")
        previous = now
        phase = item["phase"]
        if phase == "waiting":
            next_kind = "wait-" + item["lane"]
        elif phase in ("confirmed", "probing", "unpacking", "lease-blocked", "environment-blocked"):
            next_kind = item["lane"]
        elif phase in ("stopped", "published"):
            next_kind = None
        else:
            continue
        if next_kind != kind:
            durations[kind] = durations.get(kind, 0) + now - start
            kind, start = next_kind, now
    for label, seconds in durations.items():
        row["events"].append(dict(time=previous, seconds=seconds, attempt=attempt, head=rev["head"], kind=label))
    row["events"].append(dict(kind="attempt-" + phase, time=previous, attempt=attempt, head=rev["head"]))


def record(key, row, args, now):
    rev = row["revisions"][-1]
    if row["status"] == "merged":
        raise ValueError("Closed trial")
    event = dict(kind=args.kind, time=now, head=rev["head"], base=rev["base"])
    if args.kind in ("dispute", "diagnosis"):
        records = acceptance.progress_records(scope(key) + row["events"], rev)
        previous = getattr(args, "previous_verdict", None)
        if previous:
            info = summary(key, row)
            # A diagnosis may concern the imported decision itself or a
            # later peer. The queue can still point at either comparison.
            imported_round = getattr(args, "imported_round", None)
            if imported_round is None:
                imported_round = args.round
            last_scope = max((r["round"] for r in info["scope"]), default=0)
            if (args.kind != "diagnosis" or not args.round or imported_round not in (args.round, args.round - 1)
                    or imported_round <= last_scope or imported_round > info["used"] + 1
                    or imported_round + 1 < acceptance.shared_round(key, rev, row=row)):
                raise ValueError("Use the next imported verdict for diagnosis only")
            records.append(dict(acceptance.load_prior_decision(previous, rev), round=imported_round))
        if args.kind == "diagnosis" and args.round:
            records = [r for r in records if r["round"] <= args.round]
        latest, repeated, disputes = acceptance.stalled_keys(records)
        if (not latest or args.round != latest or not args.note.strip() or args.result or args.seconds is not None):
            raise ValueError("Record the decision for the latest review round")
        if args.kind == "dispute":
            causes = [dict(key=k, kind=t) for t, k in args.cause]
            keys = acceptance.cause_keys(causes, len(causes))
            if not keys or not keys <= {c["key"] for r in records if r["round"] == latest for c in r.get("causes", [])}:
                raise ValueError("Name the disputed findings from this round")
            event.update(keys=sorted(keys))
        elif repeated or disputes:
            if getattr(args, "cause", None) or any(r.get("pending") for r in records):
                raise ValueError("Diagnose only completed findings")
            event.update(keys=repeated, disputes=disputes, history=acceptance.diagnosis_history(records))
        else:
            raise ValueError("No stalled review or dispute to diagnose")
        row["events"].append(dict(event, target=rev["target"], intent=rev["intent"], round=args.round, note=args.note))
        return
    if args.kind == "carry":
        if (not args.round or not summary(key, row)["used"] < args.round <= 3
                or not args.note.strip() or args.result or args.seconds is not None):
            raise ValueError("Carry only a higher completed round and its handoff note")
        row["events"].append(dict(kind="carry", time=now, round=args.round, note=args.note))
        return
    if args.kind in KINDS:
        if gate.Tree(Path.cwd(), "HEAD").sha != rev["head"]:
            raise ValueError("Log the exact reviewed revision")
        event.update(target=rev["target"], intent=rev["intent"])
        if not args.round or not args.result or not args.note.strip():
            raise ValueError("Supply --round, --result and --note for a review")
        info = summary(key, row)
        if args.round >= acceptance.TRACKED_FROM and rev.get("requires_scope", True):
            if (args.round != info["used"]
                    or not any(r["round"] == args.round and r.get("attempt")
                               and (args.round <= 5 or r.get("progress_repair") is True
                                    or r.get("sync_repair") is True or r.get("owner_sync") is True)
                               and isinstance(r.get("owner_follow_up"), str) and r["owner_follow_up"].strip()
                               and not r.get("pending") and type(r.get("approved")) is bool
                               and all(r.get(k) == rev[k] for k in ("head", "base", "target", "intent"))
                               for r in info["scope"])):
                raise ValueError("Log only after the corresponding completed follow-up")
        elif args.round < info["used"] or args.round > info["used"] + 1:
            raise ValueError("Follow the existing round history")
        if args.round > info["used"]:
            prior = acceptance.progress_records(info["scope"] + row["events"], rev, pr=key)
            acceptance.check_progress(prior)
            if args.round >= acceptance.TRACKED_FROM:
                decisions = [r for r in prior if r.get("kind") not in ("dispute", "diagnosis")]
                sources = [r for r in decisions if r["round"] == args.round - 1 and r.get("head")]
                if not sources or any(r.get("head") == rev["head"] for r in decisions):
                    raise ValueError("Require a new revision after recorded blockers")
                head = gate.Tree(Path.cwd(), "HEAD")
                old = sources[0]
                if any(r.get("result") == "blocked" or acceptance.has_blocking_gaps(r) for r in sources):
                    if acceptance.patch_changes(head, old) == acceptance.patch_changes(head, rev):
                        raise ValueError("A code repair needs a changed PR diff")
                elif (not any(r.get("kind") == "code" and r.get("result") == "approved" for r in sources)
                      or not acceptance.unchanged_code_sync(head, old, rev)):
                    raise ValueError("Require an unchanged approved patch on an advanced target")
        if any(e["kind"] in KINDS and e.get("round") == args.round and
               (e["kind"] in ("carry", args.kind) or any(e[k] != rev[k] for k in ("head", "base", "intent", "target")))
               for e in row["events"]):
            raise ValueError("Only distinct same-comparison reviews share a round")
        if any(r["round"] == args.round and (r.get("head") != rev["head"] or
               r.get("base") != rev["base"] or any(r.get(k, rev[k]) != rev[k] for k in ("target", "intent"))) for r in info["scope"]):
            raise ValueError("Round reserved for another comparison")
        if args.result == "blocked":
            causes = [dict(key=key, kind=kind) for kind, key in getattr(args, "cause", [])]
            if not causes:
                raise ValueError("Record --cause proof|defect KEY for each blocking cause")
            acceptance.cause_keys(causes, len(causes))
            event["causes"] = causes
        event.update(round=args.round, result=args.result)
    if args.seconds is not None:
        if not math.isfinite(args.seconds) or args.seconds < 0:
            raise ValueError("Invalid elapsed seconds")
        event["seconds"] = args.seconds
    if args.note:
        event["note"] = args.note
    row["events"].append(event)


def main():
    os.umask(0o077)
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="action", required=True)
    offline = commands.add_parser("check", help="Check committed local HEAD before pushing")
    offline.add_argument("--base", default="origin/main")
    offline.add_argument("--observations", type=Path)
    offline.add_argument("--ui", action="store_true")
    commands.add_parser("report")
    for action in ("queue", "claim", "context", "status", "pause", "finish", "log", "timings"):
        command = commands.add_parser(action)
        command.add_argument("--pr", type=int, required=True)
        if action == "queue":
            command.add_argument("--after", type=int, action="append", default=[])
        if action == "timings":
            command.add_argument("journal", type=Path)
        if action == "log":
            command.add_argument("kind", choices=KINDS+EVENTS)
            command.add_argument("--seconds", type=float)
            command.add_argument("--note", default="")
            command.add_argument("--round", type=int)
            command.add_argument("--previous-verdict", type=Path, help="Imported decision for a stalled handoff")
            command.add_argument("--imported-round", type=int, help="Round of the imported rejection (defaults to --round)")
            command.add_argument("--cause", nargs=2, action="append", default=[], metavar=("KIND", "KEY"))
            command.add_argument("--result", choices=("approved", "blocked"))
    args = parser.parse_args()
    if getattr(args, "imported_round", None) is not None and not args.previous_verdict:
        parser.error("--imported-round requires --previous-verdict")
    action = args.action
    if action == "check":
        if subprocess.check_output(["git", "status", "--porcelain", "--untracked-files=all"]):
            raise ValueError("Commit the candidate in a clean worktree first")
        observations = None
        if args.observations:
            observations = json.loads(args.observations.read_text(), object_pairs_hook=gate.unique)
            if not isinstance(observations, dict):
                raise ValueError("Expected an observation map")
        return check(gate.Tree(Path.cwd(), args.base), gate.Tree(Path.cwd(), "HEAD"), observations, args.ui)
    if action == "report":
        with ledger() as rows:
            return report(rows)
    key = str(args.pr)
    if action in ("claim", "queue"):
        if action == "claim":
            with ledger() as rows:
                if key not in rows:
                    raise ValueError("Queue this PR first")
                parents = rows[key]["revisions"][-1]["parents"]
        else:
            parents = args.after
        snapshot = candidate(args.pr, parents)
    if action == "finish":
        merged = current(args.pr)
    with ledger(key if action == "log" else None) as rows:
        now = time.time()
        if action == "queue":
            enqueue(rows, key, snapshot, now)
        if key not in rows:
            raise ValueError("Queue this PR first")
        row = rows[key]
        if action == "context":
            return context(key, row, gate.Tree(Path.cwd(), "HEAD"))
        if action == "claim":
            claim(rows, key, snapshot, now)
        elif action == "pause" and row["status"] != "merged":
            row["status"] = "paused"
            row["events"].append(dict(kind="pause", time=now))
        elif action == "finish":
            if not merged.get("merged") or merged["head"]["sha"] != row["revisions"][-1]["head"]:
                raise ValueError("Require a merged PR at the recorded head")
            if row["status"] != "merged":
                row.update(status="merged", finished=now)
        elif action == "timings":
            timings(key, row, args.journal)
        elif action == "log":
            record(key, row, args, now)
        return dict(**summary(key, row), order_and_overlaps=list(queue(rows, key).items()))


if __name__ == "__main__":
    try:
        print(json.dumps(main(), indent=2))
    except (OSError, ValueError, subprocess.CalledProcessError) as error:
        sys.exit(str(error))
