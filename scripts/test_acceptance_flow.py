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
        events = [("reviewed", None), ("building", None), ("waiting", "mac"), ("unpacking", "mac"),
                  ("passed", "mac"), ("waiting", "vm"), ("probing", "vm"), ("published", None)]
        path.write_text("\n".join(json.dumps(dict(self.rev, time=i, phase=phase, lane=lane, attempt=42, pr=1))
                                  for i, (phase, lane) in enumerate(events)))
        flow.timings("1", row, path)
        with self.assertRaisesRegex(ValueError, "duplicate"):
            flow.timings("1", row, path)
        with self.assertRaisesRegex(ValueError, "stale"):
            flow.timings("2", self.rows["2"], path)
        summary = flow.report(self.rows)
        self.assertEqual(summary["seconds"]["mac"]["median"], 2)
        self.assertEqual(summary["seconds"]["wait-vm"]["median"], 1)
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

    def test_atomic_rollback_and_persistence(self):
        with flow.ledger() as rows:
            rows.update(self.rows)
        with self.assertRaises(ValueError), flow.ledger() as rows:
            rows.clear()
            raise ValueError("interrupted")
        with flow.ledger() as rows:
            self.assertEqual(rows, self.rows)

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
        self.assertEqual(flow.summary("1", row)["remaining"], 2)
        with self.assertRaises(ValueError):
            flow.record("1", row, args, 16)
        flow.enqueue(self.rows, "1", dict(self.rev, head="c"*40), 17)
        mock.return_value.sha = "c"*40
        args.kind = "preflight"
        with self.assertRaises(ValueError):
            flow.record("1", row, args, 18)
        args.round = 2
        flow.record("1", row, args, 19)
        self.assertEqual(flow.summary("1", row)["remaining"], 1)
        args.round = 4
        with self.assertRaises(ValueError):
            flow.record("1", row, args, 20)


if __name__ == "__main__":
    unittest.main()
