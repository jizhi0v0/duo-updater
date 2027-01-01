import argparse
import json
from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest.mock import patch

import acceptance_flow as flow


class Offline(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        self.git("init", "-q")
        self.file = self.root / "App/Sources/Example.swift"
        self.file.parent.mkdir(parents=True)
        self.file.write_text("old")
        folder = self.root / "scripts/acceptance/example"
        folder.mkdir(parents=True)
        (folder / "build.sh").write_text("exit 1")
        (folder / "TEST_MAPPING").write_text(json.dumps(
            dict(paths=["App/Sources/Example.swift"], presubmit=["add", "remove"])))
        self.base = self.commit()

    def git(self, *args):
        subprocess.run(["git", "-c", "user.name=Test", "-c", "user.email=test@example.invalid",
                        "-c", "commit.gpgsign=false", *args], cwd=self.root, check=True)

    def commit(self):
        self.git("add", ".")
        self.git("commit", "-qm", "fixture")
        return flow.gate.Tree(self.root, "HEAD")

    def test_both_sides_of_rename_and_missing_mapping(self):
        self.file.rename(self.file.with_name("Moved.swift"))
        head = self.commit()
        self.assertEqual(flow.compare(self.base, head), ["App/Sources/Example.swift", "App/Sources/Moved.swift"])
        with self.assertRaisesRegex(ValueError, "No TEST_MAPPING for App/Sources/Moved"):
            flow.check(self.base, head)

    def test_ui_requires_registered_case_ids_and_both_lanes(self):
        self.file.write_text("new")
        head = self.commit()
        result = flow.check(self.base, head)
        self.assertFalse(result["observations_checked"])
        observations = dict.fromkeys(flow.FIELDS + flow.UI, ["example/add", "example/remove"])
        self.assertTrue(flow.check(self.base, head, observations)["observations_checked"])
        for key, values in (("vm", ["example/add"]), ("during_refresh", []), ("negative", ["fake/add"])):
            with self.subTest(key=key), self.assertRaisesRegex(ValueError, key):
                flow.check(self.base, head, dict(observations, **{key: values}))

    def test_admission_and_turn_release_from_cli(self):
        self.file.write_text("updated")
        head = self.commit()
        data = dict(base=dict(ref="main", sha=self.base.sha), head=dict(sha=head.sha),
                    draft=False, title="Example", body="## Intent\nDo the thing")
        changed = ["App/Sources/Example.swift"]
        def invoke(action, pr=1):
            with patch("sys.argv", ["flow", action, "--pr", str(pr)] +
                       (["--after", "9"] if action == "queue" else [])):
                return flow.main()
        with patch.object(flow, "STATE", self.root / ".git/pilot"), patch.object(Path, "cwd", return_value=self.root), \
                patch.object(flow.gate, "request", return_value=(data, changed)), \
                patch.object(flow, "current", return_value={"merged": False}) as live:
            with self.assertRaisesRegex(ValueError, "predecessor"):
                invoke("queue")
            live.return_value = dict(merged=True, head=data["head"])
            with patch.dict(data, draft=True), self.assertRaisesRegex(ValueError, "Draft"):
                invoke("queue")
            changed.append("other")
            with self.assertRaisesRegex(ValueError, "differ"):
                invoke("queue")
            changed.pop()
            self.assertEqual(invoke("queue")["status"], "queued")
            self.assertEqual(invoke("claim")["status"], "active")
            invoke("queue", 2)
            invoke("pause")
            self.assertEqual(invoke("claim", 2)["status"], "active")
            invoke("queue")
            self.assertEqual(invoke("finish", 2)["status"], "merged")
            self.assertEqual(invoke("claim")["status"], "active")

            with patch.dict(data, base=dict(ref="main", sha=self.commit_extra())), \
                    patch.object(flow.gate, "Tree", side_effect=[head, self.extra]), \
                    self.assertRaisesRegex(ValueError, "Integrate"):
                invoke("queue")

    def commit_extra(self):
        (self.root / "other").write_text("new base")
        self.extra = self.commit()
        return self.extra.sha

    def test_candidate_distinguishes_policy_scope_and_code_only_patch_changes(self):
        policy = "scripts/acceptance.py"
        (self.root / "scripts").mkdir(exist_ok=True)
        (self.root / policy).write_text("policy")
        policy_head = self.commit()
        (self.root / policy).unlink()
        guide = self.root / "guide.md"
        guide.write_text("guide")
        original = self.commit()
        self.git("commit", "-q", "--allow-empty", "-m", "empty")
        empty = flow.gate.Tree(self.root, "HEAD")
        guide.write_text("repair")
        fixed = self.commit()
        def candidate(head, files):
            data = dict(base=dict(ref="main", sha=self.base.sha), head=dict(sha=head.sha),
                        title="Example", body="## Intent\nUpdate guide", draft=False)
            self.git("switch", "-q", "--detach", head.sha)
            with patch.object(flow.gate, "request", return_value=(data, files)):
                return flow.candidate(1, [])
        with patch.object(flow, "STATE", self.root / ".git/pilot"), patch.object(Path, "cwd", return_value=self.root):
            rows = {}
            before = candidate(original, ["guide.md"])
            flow.enqueue(rows, "1", before, 1)
            row = rows["1"]
            row["events"].append(dict(before, kind="code", round=3, result="blocked",
                                      causes=[dict(key="guide", kind="proof")]))
            args = argparse.Namespace(kind="code", round=4, result="approved", note="checked", seconds=None)
            for head, files, message in [(policy_head, [policy], "completed follow-up"), (empty, ["guide.md"], "changed PR diff")]:
                flow.enqueue(rows, "1", candidate(head, files), 2)
                with self.assertRaisesRegex(ValueError, message):
                    flow.record("1", row, args, 3)
                self.assertEqual(flow.summary("1", row)["used"], 3)
            flow.enqueue(rows, "1", candidate(fixed, ["guide.md"]), 4)
            flow.record("1", row, args, 5)
            self.assertEqual(flow.summary("1", row)["used"], 4)

    def test_flow_policy_selection_and_complete_review_context(self):
        import acceptance
        files = ["scripts/acceptance_flow.py", "scripts/test_acceptance_flow.py"]
        for name in files:
            (self.root / name).write_text("original " + name)
        base = self.commit()
        for name in files:
            (self.root / name).write_text("changed " + name)
            head = self.commit()
            plan = flow.check(base, head)["plan"]
            self.assertEqual(plan["policy"], [name])
            with self.assertRaisesRegex(ValueError, "review"):
                flow.gate.verify(plan, flow.REPO, 1, 1, [], "")
            packet = acceptance.packet("test", plan, base, head)
            for source in files:
                self.assertIn((self.root / source).read_text(), packet)
            base = head

    def test_review_context_separates_repair_from_baseline_and_filters_private_notes(self):
        self.file.write_text("repair")
        head = self.commit()
        rev = dict(target="main", intent="keep selection", head=head.sha, base=self.base.sha)
        prior = dict(rev, head=self.base.sha, round=1, kind="code", note="Previous finding")
        row = dict(revisions=[rev], events=[prior, dict(prior, intent="different", note="Wrong goal"),
                                           dict(prior, target="next", note="Wrong target"),
                                           dict(prior, **rev, note="Peer decision"),
                                           dict(prior, kind="pause", note="Private note")])
        with patch.object(flow, "STATE", self.root):
            with self.assertRaisesRegex(ValueError, "Requeue"):
                flow.context("1", row, self.base)
            data = flow.context("1", row, head)
            self.assertEqual([r["note"] for r in data["prior"]], ["Previous finding"])
            self.assertIn("+repair", data["repair_diff"])
            folder = self.root / "scope-reviews" / flow.REPO / "1"
            folder.mkdir(parents=True)
            row["events"] = []
            for i, change in enumerate(({}, dict(head=head.sha), dict(pending=True),
                                        dict(intent="other"), dict(target="other")), 1):
                record = dict(prior, round=i, attempt=i, gaps=[f"gap-{i}"],
                              coverage=[dict(case="row", observation=f"saw-{i}")])
                record.update(change)
                (folder / f"round-{i}.json").write_text(json.dumps(record))
            data = flow.context("1", row, head)
            self.assertIn("+repair", data["repair_diff"])
            for i in range(1, 6):
                self.assertEqual(f"gap-{i}" in data["evidence"], i == 1)
                self.assertEqual(f"saw-{i}" in data["evidence"], i == 1)
            rev["base"] = head.sha
            row["events"] = [dict(prior, round=6)]
            data = flow.context("1", row, head)
            self.assertNotIn("repair_diff", data)
            for field in ("baseline_paths", "combined_paths"):
                self.assertIn("Example.swift", data[field])

    def test_unrelated_change_needs_no_machine_plan(self):
        (self.root / "README.md").write_text("example")
        self.assertIsNone(flow.check(self.base, self.commit())["plan"])


class Scheduling(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        state = patch.object(flow, "STATE", Path(temp.name))
        state.start()
        self.addCleanup(state.stop)
        self.rev = dict(head="a"*40, base="b"*40, intent="goal", target="main", files=["app"], dual=True, parents=[])
        self.rows = {}
        flow.enqueue(self.rows, "1", self.rev, 10)
        flow.enqueue(self.rows, "2", dict(self.rev, files=["app", "test"]), 11)
        flow.enqueue(self.rows, "3", dict(self.rev, target="feature"), 12)

    def test_queue_is_per_target_and_stale_comparison_cannot_claim(self):
        self.assertEqual(flow.queue(self.rows, "1"), {"1": ["app"], "2": ["app"]})
        with self.assertRaisesRegex(ValueError, "another|Another"):
            flow.claim(self.rows, "2", self.rows["2"]["revisions"][-1], 14)
        with self.assertRaisesRegex(ValueError, "Requeue"):
            flow.claim(self.rows, "1", dict(self.rev, base="c"*40), 15)
        for key in ("1", "3"):
            flow.claim(self.rows, key, self.rows[key]["revisions"][-1], 16)
        with self.assertRaisesRegex(ValueError, "Pause"):
            flow.enqueue(self.rows, "1", dict(self.rev, head="c"*40), 17)
        self.assertEqual(flow.report(self.rows)["seconds"]["queue"], dict(n=2, median=5, p90=6))

    def test_journal_measures_completed_attempt_only_once(self):
        path = flow.STATE / "progress"
        row = self.rows["1"]
        events = [("reviewed", None), ("building", None), ("waiting", "mac"), ("confirmed", "mac"), ("unpacking", "mac"),
                  ("passed", "mac"), ("waiting", "vm"), ("confirmed", "vm"), ("lease-blocked", "vm"),
                  ("waiting", "vm"), ("confirmed", "vm"), ("probing", "vm"), ("published", None)]
        path.write_text("\n".join(json.dumps(dict(self.rev, time=i, phase=phase, lane=lane, attempt=42, pr=1))
                                  for i, (phase, lane) in enumerate(events)))
        flow.timings("1", row, path)
        with self.assertRaisesRegex(ValueError, "duplicate"):
            flow.timings("1", row, path)
        with self.assertRaisesRegex(ValueError, "stale"):
            flow.timings("2", self.rows["2"], path)
        summary = flow.report(self.rows)
        self.assertEqual(summary["seconds"]["mac"]["median"], 3)
        self.assertEqual(summary["seconds"]["wait-vm"], dict(n=1, median=2, p90=2))
        self.assertEqual(summary["seconds"]["vm"], dict(n=1, median=4, p90=4))
        self.assertIsNone(summary["percent"]["ci_cancelled"])
        self.assertEqual(flow.scope("1"), [])

    def test_first_twenty_include_paused_without_counting_unrelated_work(self):
        for i in range(4, 25):
            flow.enqueue(self.rows, str(i), dict(self.rev, dual=i != 4), 20+i)
        self.rows["1"]["status"] = "paused"
        report = flow.report(self.rows)
        self.assertEqual(len(report["prs"]), 20)
        self.assertEqual(report["prs"]["1"], "paused")
        self.assertNotIn("4", report["prs"])
        self.assertNotIn("22", report["prs"])

    def test_hold_supervisor_lock_through_publication(self):
        import acceptance
        replace = Path.replace
        def publish(path, target):
            with self.assertRaisesRegex(ValueError, "active"):
                with acceptance.review_history(1):
                    self.fail("Supervisor read the old budget")
            return replace(path, target)
        with patch.object(acceptance, "REVIEW_STATE", flow.STATE / "scope-reviews"), \
                patch.object(Path, "replace", publish), flow.ledger("1") as rows:
            rows.update(self.rows)
        with flow.ledger() as rows:
            self.assertEqual(rows, self.rows)

    def test_report_counts_code_and_scope_by_round(self):
        self.rows["1"]["events"] = [dict(kind="code", round=1, result="blocked"),
                                    dict(kind="preflight", round=1, result="approved")]
        self.assertEqual(flow.report(self.rows)["first_rejected"], 1)
        self.assertEqual(flow.report(self.rows)["after_approval"], 0)
        self.rows["1"]["events"].append(dict(kind="code", round=2, result="approved"))
        self.assertEqual(flow.report(self.rows)["after_approval"], 1)

    def test_carry_prior_budget_without_granting_review_credit(self):
        import acceptance
        row = self.rows["1"]
        args = argparse.Namespace(kind="carry", result=None, round=2, seconds=None, note="Prior PR gaps")
        with flow.ledger("1") as rows:
            flow.record("1", row, args, 15)
            rows.update(self.rows)
        with patch.object(acceptance, "REVIEW_STATE", flow.STATE / "scope-reviews"):
            self.assertEqual(acceptance.shared_round(1, self.rev), 3)
        with self.assertRaises(ValueError):
            flow.record("1", row, args, 16)
        self.assertIsNone(flow.summary("1", row)["remaining"])
        self.assertEqual(flow.scope("1"), [])
        self.assertEqual(flow.report(self.rows)["after_approval"], 0)

    def test_atomic_rollback_and_persistence(self):
        with flow.ledger() as rows:
            rows.update(self.rows)
        with self.assertRaises(ValueError), flow.ledger() as rows:
            rows.clear()
            raise ValueError("interrupted")
        with flow.ledger() as rows:
            self.assertEqual(rows, self.rows)

    def test_blocked_code_requires_typed_causes(self):
        self.check_causes("code")

    def test_blocked_preflight_requires_typed_causes(self):
        self.check_causes("preflight")

    def check_causes(self, kind):
        argv = ["flow", "log", "--pr", "1", kind, "--round", "1", "--result", "blocked",
                "--note", "Possible overwrite"]
        with flow.ledger() as rows:
            rows.update(self.rows)
        with patch.object(flow.gate, "Tree") as tree:
            tree.return_value.sha = self.rev["head"]
            for suffix in ([], ["--cause", "typo", "writer"], ["--cause", "proof", "writer"] * 2):
                with patch("sys.argv", argv + suffix), self.assertRaises(ValueError):
                    flow.main()
                with flow.ledger() as rows:
                    self.assertEqual(rows, self.rows)
            with patch("sys.argv", argv + ["--cause", "proof", "writer"]):
                self.assertEqual(flow.main()["events"][-1]["causes"], [dict(kind="proof", key="writer")])
            with flow.ledger() as rows:
                event = rows["1"]["events"][-1]
                self.assertEqual((event["kind"], event["result"]), (kind, "blocked"))
                self.assertEqual(event["causes"], [dict(kind="proof", key="writer")])

    def test_code_log_can_only_join_a_completed_matching_owner_review(self):
        self.check_owner_logging(False)

    def test_code_log_can_join_a_sixth_round_repair(self):
        self.check_owner_logging(True)

    def test_code_log_can_join_a_disputed_sync(self):
        self.check_owner_logging(False, disputed=True)

    def check_owner_logging(self, sixth_repair, disputed=False):
        directory = flow.STATE / "scope-reviews" / flow.REPO / "1"
        directory.mkdir(parents=True)
        with flow.ledger() as rows:
            rows.update(self.rows)
        with patch.object(flow.gate, "Tree") as tree:
            tree.return_value.sha = self.rev["head"]
            for n in range(4, 13):
                argv = ["flow", "log", "--pr", "1", "code", "--round", str(n),
                        "--result", "approved", "--note", "checked"]
                record = dict(self.rev, round=n, attempt=10+n, owner_follow_up="Check path", approved=False, gaps=["path"])
                path = directory / f"round-{n}.json"
                if n >= 6:
                    path.write_text(json.dumps(record))
                    with patch("sys.argv", argv), self.assertRaises(ValueError):
                        flow.main()
                    if disputed and n >= 7:
                        record.update(owner_sync=True, override_sync=True)
                    elif n >= 8:
                        record["progress_repair"] = True
                    else:
                        record["owner_sync" if n == 6 and not sixth_repair else "sync_repair"] = True
                for change in (dict(owner_follow_up=None), dict(owner_follow_up=" "), dict(pending=True),
                               dict(intent="other"), dict(attempt=None), dict(approved=None)):
                    path.write_text(json.dumps(dict(record, **change)))
                    with patch("sys.argv", argv), self.assertRaises(ValueError):
                        flow.main()
                path.write_text(json.dumps({k: v for k, v in record.items() if k != "attempt"}))
                with patch("sys.argv", argv), self.assertRaises(ValueError):
                    flow.main()
                path.write_text(json.dumps(record))
                with patch("sys.argv", [*argv[:4], "preflight", *argv[5:]]):
                    self.assertEqual(flow.main()["used"], n)
                with patch("sys.argv", argv):
                    self.assertIsNone(flow.main()["remaining"])
                    with self.assertRaises(ValueError):
                        flow.main()
                with flow.ledger() as rows:
                    event = rows["1"]["events"][-1]
                    self.assertEqual((event["kind"], event["round"], event["result"]), ("code", n, "approved"))

    def test_diagnosis_is_limited_to_the_stalled_round_and_cause_set(self):
        row = self.rows["1"]
        first = dict(self.rev, kind="preflight", result="blocked", round=1,
                     causes=[dict(key="missing-row", kind="proof")])
        row["events"] = [first, dict(first, kind="code")]
        flow.acceptance.check_progress(row["events"])
        row["events"].append(dict(first, kind="code", round=2, causes=[dict(key="missing-row", kind="defect")]))
        with self.assertRaisesRegex(ValueError, "missing-row"):
            flow.acceptance.check_progress(row["events"])
        args = argparse.Namespace(kind="diagnosis", result=None, round=1, seconds=None, note="User clarified expected row")
        with self.assertRaises(ValueError):
            flow.record("1", row, args, 16)
        args.round = 2
        flow.record("1", row, args, 17)
        flow.acceptance.check_progress(row["events"])
        extra = [dict(key="extra", kind="proof")]
        row["events"][1]["causes"] = first["causes"] + extra
        row["events"].append(dict(first, round=2, causes=extra))
        with self.assertRaisesRegex(ValueError, "extra"):
            flow.acceptance.check_progress(row["events"])
        flow.record("1", row, args, 18)
        flow.acceptance.check_progress(row["events"])
        self.assertEqual(flow.summary("1", row)["used"], 2)
        self.assertFalse(flow.scope("1"))
        row["events"].append(dict(first, round=3))
        with self.assertRaisesRegex(ValueError, "missing-row"):
            flow.acceptance.check_progress(row["events"])

    def test_scope_to_code_only_and_disputes_keep_the_original_evidence(self):
        directory = flow.STATE / "scope-reviews" / flow.REPO / "1"
        directory.mkdir(parents=True)
        cause = dict(key="wrong-copy", kind="defect")
        previous = dict(self.rev, round=3, attempt=3, approved=False, gaps=["[P1] wrong copy"], causes=[cause])
        path = directory / "round-3.json"
        path.write_text(json.dumps(previous))
        row = self.rows["1"]
        args = argparse.Namespace(kind="dispute", round=3, note="Unresolved expectations", result=None,
                                  seconds=None, cause=[("defect", "wrong-copy")])
        flow.record("1", row, args, 1)
        flow.enqueue(self.rows, "1", dict(self.rev, head="c"*40, requires_scope=False), 2)
        with patch.object(flow.gate, "Tree") as tree:
            tree.return_value.sha = "c"*40
            tree.return_value.raw.side_effect = lambda *a: str(a).encode()
            code = argparse.Namespace(kind="code", round=4, result="blocked", note="Wrong copy", seconds=None,
                                      cause=args.cause)
            with self.assertRaisesRegex(ValueError, "ask the user.*wrong-copy"):
                flow.record("1", row, code, 3)
            self.assertEqual(flow.summary("1", row)["used"], 3)
            args.kind, args.note, args.cause = "diagnosis", "User specified target", []
            flow.record("1", row, args, 4)
            flow.record("1", row, code, 5)
            self.assertEqual(flow.summary("1", row)["used"], 4)
            flow.enqueue(self.rows, "1", dict(self.rev, head="d"*40, requires_scope=False), 6)
            tree.return_value.sha = "d"*40
            code.round = 5
            with self.assertRaisesRegex(ValueError, "recurring.*wrong-copy"):
                flow.record("1", row, code, 7)
            self.assertEqual(json.loads(path.read_text()), previous)

    def test_cannot_advance_code_past_stalled_scope(self):
        row = self.rows["1"]
        row["events"] = [dict(self.rev, kind="code", result="blocked", round=n,
                         causes=[dict(key="case", kind="proof")]) for n in (1, 2)]
        args = argparse.Namespace(kind="code", round=3, result="approved", note="checked", seconds=None)
        with patch.object(flow.gate, "Tree") as tree:
            tree.return_value.sha = self.rev["head"]
            with self.assertRaisesRegex(ValueError, "recurring"):
                flow.record("1", row, args, 3)
            flow.record("1", row, argparse.Namespace(kind="diagnosis", round=2, result=None, note="User decision", seconds=None), 4)
            flow.record("1", row, args, 5)
            self.assertEqual(flow.summary("1", row)["used"], 3)

    def test_code_only_sync_after_approval_requires_advanced_base_and_unchanged_diff(self):
        row = self.rows["1"]
        row["events"] = [dict(self.rev, kind="code", round=3, result="approved")]
        rev = dict(self.rev, head="c"*40, requires_scope=False)
        flow.enqueue(self.rows, "1", rev, 2)
        args = argparse.Namespace(kind="code", round=4, result="approved", note="Reviewed sync", seconds=None)
        with patch.object(flow.gate, "Tree") as tree:
            tree.return_value.sha = rev["head"]
            tree.return_value.git.side_effect = lambda op, parent, child: parent
            with self.assertRaisesRegex(ValueError, "advanced target"):
                flow.record("1", row, args, 3)
            flow.enqueue(self.rows, "1", dict(rev, base="d"*40), 4)
            with patch.object(flow.acceptance, "patch_changes", side_effect=[b"old", b"changed"]), \
                    self.assertRaisesRegex(ValueError, "unchanged approved"):
                flow.record("1", row, args, 5)
            flow.record("1", row, args, 6)
        self.assertEqual(flow.summary("1", row)["used"], 4)

    def test_code_only_reviews_continue_with_distinct_blockers(self):
        row = self.rows["1"]
        with patch.object(flow.gate, "Tree") as tree:
            tree.return_value.raw.side_effect = lambda *a: str(a).encode()
            for n in range(1, 12):
                rev = dict(self.rev, requires_scope=False, head=f"{n:040x}")
                flow.enqueue(self.rows, "1", rev, n)
                tree.return_value.sha = rev["head"]
                args = argparse.Namespace(kind="code", round=n, result="blocked", note="Broken path",
                                          cause=[("defect", f"path-{n}")], seconds=None)
                flow.record("1", row, args, n)
            args.round += 1
            with self.assertRaisesRegex(ValueError, "new revision"):
                flow.record("1", row, args, 12)
        self.assertEqual(flow.summary("1", row)["used"], 11)

    def test_scope_and_code_share_one_round_without_reset(self):
        directory = flow.STATE / "scope-reviews" / flow.REPO / "1"
        directory.mkdir(parents=True)
        (directory / "round-1.json").write_text(json.dumps(
            dict(round=1, head=self.rev["head"], base=self.rev["base"], approved=True)))
        args = argparse.Namespace(kind="code", result="approved", round=1, seconds=None, note="checked")
        row = self.rows["1"]
        tree = patch.object(flow.gate, "Tree")
        mock = tree.start()
        self.addCleanup(tree.stop)
        mock.return_value.sha = self.rev["head"]
        flow.record("1", row, args, 15)
        self.assertIsNone(flow.summary("1", row)["remaining"])
        with self.assertRaises(ValueError):
            flow.record("1", row, args, 16)
        flow.enqueue(self.rows, "1", dict(self.rev, head="c"*40), 17)
        mock.return_value.sha = "c"*40
        args.kind = "preflight"
        with self.assertRaises(ValueError):
            flow.record("1", row, args, 18)
        args.round = 2
        flow.record("1", row, args, 19)
        self.assertIsNone(flow.summary("1", row)["remaining"])
        args.round = 4
        with self.assertRaises(ValueError):
            flow.record("1", row, args, 20)


if __name__ == "__main__":
    unittest.main()
