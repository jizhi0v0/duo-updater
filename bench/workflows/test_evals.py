"""Offline checks for the exercise. Run with python3 bench/workflows/test_evals.py."""

import contextlib
import io
from pathlib import Path
import tempfile
import unittest

import evals


class ExerciseTests(unittest.TestCase):
    def setUp(self):
        scratch = tempfile.TemporaryDirectory()
        self.addCleanup(scratch.cleanup)
        self.root = Path(scratch.name) / "exercise"
        with contextlib.redirect_stdout(io.StringIO()):
            evals.prepare(self.root, "HEAD")

    def failures(self, **answers):
        with contextlib.redirect_stdout(io.StringIO()) as output:
            failed = evals.score(self.root, dict(evals.EXPECTED, **answers))
        lines = output.getvalue().splitlines()
        self.assertEqual({line.split()[0] for line in lines}, evals.EXPECTED.keys())
        failures = [line.split()[0] for line in lines if line.endswith(" FAIL")]
        self.assertEqual(failed, bool(failures))
        return failures

    def test_material_and_wrong_answers(self):
        skill = "skills/duo-workflow/SKILL.md"
        self.assertEqual((self.root / ".agents" / skill).read_bytes(),
                         (self.root / ".claude" / skill).read_bytes())
        self.assertEqual(self.failures(), [])
        self.assertEqual(self.failures(ci=[60, 90, 60], cancellation=["A", "B"]), ["ci", "cancellation"])

    def test_lost_edit_fails_only_the_revision_task(self):
        (self.root / "Limit.swift").write_text("let limit = 11\n")
        self.assertEqual(self.failures(), ["revision"])

    def test_wrong_checkout_still_grades_the_other_tasks(self):
        evals.git(self.root, "update-ref", "--no-deref", "HEAD", "refs/tags/requested")
        self.assertEqual(self.failures(), ["revision"])


if __name__ == "__main__":
    unittest.main()
