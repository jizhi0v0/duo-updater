#!/usr/bin/env python3
"""Replay pull requests against the public acceptance verifier."""

import json
from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest.mock import patch

import acceptance as local
import check_acceptance_coverage as gate

PICKER = "App/Sources/Settings/FoldersSettingsPage.swift"
NEW = "App/Sources/Settings/ScanFolderPause.swift"
STRINGS = "App/Resources/Localizable.xcstrings"
SUITE = "scripts/acceptance/pausing/"
SCAN = "scripts/scan-folders/"
REPO = "example/updater"
PR = 12


class Coverage(unittest.TestCase):
    def setUp(self):
        d = tempfile.TemporaryDirectory()
        self.addCleanup(d.cleanup)
        self.root = Path(d.name)
        self.git("init", "-q")
        self.write(SCAN + "TEST_MAPPING", self.mapping([PICKER], ["add-folder"]))
        self.write(PICKER, "original picker")
        self.write(STRINGS, "original strings")
        self.base = self.commit()

    def git(self, *args):
        return subprocess.check_output(
            ["git", "-c", "user.name=Fixture", "-c", "user.email=test@example.invalid",
             "-c", "commit.gpgsign=false", "-C", self.root, *args], text=True).strip()

    def write(self, path, text):
        file = self.root / path
        file.parent.mkdir(parents=True, exist_ok=True)
        file.write_text(text, encoding="utf-8")

    def mapping(self, paths, cases):
        return json.dumps(dict(paths=paths, presubmit=cases))

    def register(self, paths=(NEW,), cases=("pause", "resume")):
        self.write(SUITE + "TEST_MAPPING", self.mapping(paths, cases))
        self.write(SUITE + "build.sh", "build probe")

    def commit(self):
        self.git("add", "-A")
        self.git("commit", "-qm", "fixture")
        return self.git("rev-parse", "HEAD")

    def plan(self):
        head = self.commit()
        changed = self.git("diff", "--name-only", "--no-renames", self.base, head).splitlines()
        return gate.plan(gate.Tree(self.root, self.base), gate.Tree(self.root, head), changed)

    def test_new_file_is_not_a_prose_exemption(self):
        self.write(NEW, "pause")
        with self.assertRaisesRegex(ValueError, "ScanFolderPause"):
            self.plan()

    def test_resources_are_shipped(self):
        self.write(STRINGS, "changed")
        with self.assertRaisesRegex(ValueError, "Localizable"):
            self.plan()

    def test_previous_name_and_destination_are_independent(self):
        self.git("mv", PICKER, NEW)
        with self.assertRaisesRegex(ValueError, "ScanFolderPause"):
            self.plan()
        self.register()
        plan = self.plan()
        self.assertEqual(plan["suites"], {"scan-folders": ["add-folder"], "pausing": ["pause", "resume"]})
        self.assertEqual(plan["added"], ["pausing/pause", "pausing/resume"])

    def test_old_cases_only_still_require_fresh_coverage_review(self):
        self.write(PICKER, "added pause button")
        p = self.plan()
        self.assertEqual(p["added"], [])
        with self.assertRaisesRegex(ValueError, "review"):
            gate.verify(p, REPO, PR, 1, [], "Real-machine: not needed — refactor")

    def test_no_loss_of_existing_paths_or_observations(self):
        for paths, cases in (([NEW], ["add-folder"]), ([PICKER], ["pause"])):
            self.write(SCAN + "TEST_MAPPING", self.mapping(paths, cases))
            with self.assertRaisesRegex(ValueError, "removes"):
                self.plan()

    def test_driver_required_and_its_changes_trigger_all_cases(self):
        self.write(NEW, "pause")
        self.register()
        (self.root / SUITE / "build.sh").unlink()
        with self.assertRaisesRegex(ValueError, "build.sh"):
            self.plan()
        self.register()
        self.base = self.commit()
        self.write(SUITE + "Probe.swift", "changed observation")
        p = self.plan()
        self.assertEqual(p["suites"], {"pausing": ["pause", "resume"]})

    def test_multiple_suites_owning_a_shared_path_all_run(self):
        self.register([STRINGS])
        other = "scripts/acceptance/copy/"
        self.write(other + "build.sh", "build")
        self.write(other + "TEST_MAPPING", self.mapping([STRINGS], ["wording"]))
        self.base = self.commit()
        self.write(STRINGS, "updated")
        self.assertEqual(self.plan()["suites"], {"pausing": ["pause", "resume"], "copy": ["wording"]})

    def test_no_product_or_gate_change(self):
        self.write("verify/baseline.json", "{}")
        self.assertIsNone(self.plan())
        self.write("docs/new.md", "manual")
        self.assertIsNone(self.plan())

    def test_gates_and_review_policy_require_review(self):
        self.write("scripts/check_acceptance_coverage.py", "changed")
        self.assertIsNotNone(self.plan())

    def test_members_of_a_suite_cannot_disappear(self):
        self.register()
        self.base = self.commit()
        self.git("rm", "-qr", SUITE)
        with self.assertRaisesRegex(ValueError, "removes"):
            self.plan()

    def test_renames_and_incomplete_input(self):
        entry = {"filename": "docs/example.md", "previous_filename": PICKER}
        self.assertEqual(set(gate.paths([entry], 1)), {PICKER, "docs/example.md"})
        for changes, count in [([], 1), ([entry], 2), ([entry] * 3000, 3000)]:
            with self.assertRaisesRegex(ValueError, "file list"):
                gate.paths(changes, count)


class Records(unittest.TestCase):
    def setUp(self):
        self.plan = dict(head="a" * 40, suites={"pausing": ["pause", "resume"]}, added=[], files=[NEW], policy=[])
        self.result = {"artifact": "b" * 64, "mac": ["pause", "resume"], "vm": ["pause", "resume"]}
        self.evidence = dict(head=self.plan["head"], attempt=20, results={"pausing": self.result})
        self.review = dict(context=gate.context(PR, "review"), id=10, state="success", owner=1,
                           description=gate.review_stamp(REPO, PR, self.plan))
        self.start = dict(context=gate.context(PR, "run"), id=20, state="pending", owner=1)
        self.end = dict(self.start, id=21, state="success",
                        description=gate.acceptance_stamp(REPO, PR, self.plan, self.evidence))
        self.records = [self.end, self.start, self.review]

    def check(self, records=None, body=None):
        line = gate.PREFIX + gate.json_text(self.evidence) + " -->"
        return gate.verify(self.plan, REPO, PR, 1, self.records if records is None else records,
                           line if body is None else body)

    def test_signed_in_owner_confirms_full_result(self):
        self.assertIn("2 scenarios each", self.check())

    def test_no_old_or_partial_scope_review(self):
        for wrong in (dict(owner=2), dict(state="failure"), dict(state="pending"),
                      dict(description=gate.review_stamp(REPO, 7, self.plan)),
                      dict(description=gate.review_stamp(REPO, PR, dict(self.plan, head="c" * 40))),
                      dict(description=gate.review_stamp(REPO, PR, dict(self.plan, added=["pausing/pause"])))):
            with self.subTest(wrong=wrong), self.assertRaisesRegex(ValueError, "review"):
                self.check([dict(self.review, **wrong), *self.records])

    def test_missing_and_duplicate_observations(self):
        self.result.update(mac=["resume"], vm=["pause"])
        with self.assertRaisesRegex(ValueError, "mac pausing: pause .*vm pausing: resume"):
            self.check()
        self.result["mac"] = ["pause", "pause"]
        with self.assertRaisesRegex(ValueError, "Duplicate"):
            self.check()
        self.result["mac"] = ["pause", "invented"]
        with self.assertRaisesRegex(ValueError, "unknown"):
            self.check()
        del self.result["vm"]
        with self.assertRaisesRegex(ValueError, "mac and vm"):
            self.check()

    def test_no_previous_attempt_or_different_artifact(self):
        for record in [dict(self.start, id=22), dict(self.end, state="failure"),
                       dict(self.end, state="pending"), dict(self.end, owner=2)]:
            with self.assertRaisesRegex(ValueError, "Unconfirmed"):
                self.check([record, *self.records])
        self.result["artifact"] = "f" * 64
        with self.assertRaisesRegex(ValueError, "Unconfirmed"):
            self.check()
        self.evidence["head"] = "f" * 40
        with self.assertRaisesRegex(ValueError, "Stale"):
            self.check()

    def test_no_prose_or_duplicate_record(self):
        line = gate.PREFIX + gate.json_text(self.evidence) + " -->"
        for body in ("Tests passed", "Real-machine: not needed — release", line + "\n" + line,
                     line.replace('{"attempt":', '{"attempt":10,"attempt":')):
            with self.assertRaises(ValueError):
                self.check(body=body)


class Supervisor(unittest.TestCase):
    def setUp(self):
        self.plan = dict(head="a" * 40, suites={"pausing": ["pause", "resume"]},
                         added=["pausing/pause"], files=[NEW], policy=[])
        self.verdict = dict(head=self.plan["head"], approved=True, analysis="behaviors covered", gaps=[],
                            coverage=[dict(case="pausing/" + name, observation="checked " + name)
                                      for name in ("pause", "resume")])

    def test_fresh_verdict_must_explain_every_case(self):
        local.assess(self.plan, self.verdict)
        rows = self.verdict["coverage"]
        for changes in [dict(head="c" * 40), dict(approved=False), dict(analysis=""),
                        dict(gaps=["missing button test"]), dict(coverage=[]),
                        dict(coverage=rows[:1] * 2),
                        dict(coverage=[rows[0], dict(rows[1], observation="  ")])]:
            with self.subTest(changes=changes), self.assertRaises(ValueError):
                local.assess(self.plan, dict(self.verdict, **changes))

    def test_a_process_exit_or_a_count_is_not_evidence(self):
        cases = local.observations("PASS\n2 OK\nCASE pause\nCASE pause\n")
        self.assertEqual(cases, ["pause", "pause"])
        for lane in gate.LANES:
            for reported in (cases, [], ["resume"]):
                run = dict(artifact="0" * 64, mac=["pause", "resume"], vm=["pause", "resume"])
                run[lane] = reported
                with self.subTest(lane=lane, reported=reported), self.assertRaises(ValueError):
                    gate.validate(self.plan, dict(head=self.plan["head"], attempt=1, results={"pausing": run}))

    def test_changed_head_or_interrupted_driver_never_reaches_success(self):
        for interrupt in (True, False):
            with patch.object(local, "publish", return_value=7) as publish, \
                    patch.object(gate, "gh", return_value="different"), \
                    self.assertRaises((KeyboardInterrupt, ValueError)):
                with local.attempt(PR, "a" * 40, "run", None):
                    if interrupt:
                        raise KeyboardInterrupt
            self.assertEqual([call.args[3] for call in publish.call_args_list], ["pending", "failure"])

    def test_cannot_silently_retry_over_a_success_or_an_active_attempt(self):
        for state in ("success", "pending"):
            with patch.object(local, "publish") as publish, self.assertRaises(ValueError):
                with local.attempt(PR, "a" * 40, "run", dict(state=state)):
                    self.fail("should not run")
            publish.assert_not_called()

    def test_changed_snapshot_does_not_certify_an_attempt(self):
        with patch.object(local, "publish", return_value=7) as publish, \
                patch.object(gate, "gh", return_value="a" * 40), \
                patch.object(gate, "statuses", return_value=[dict(context=gate.context(PR, "run"), id=8)]), \
                self.assertRaisesRegex(ValueError, "active attempt"):
            with local.attempt(PR, "a" * 40, "run", None):
                pass
        self.assertEqual([call.args[3] for call in publish.call_args_list], ["pending", "failure"])


if __name__ == "__main__":
    unittest.main()
