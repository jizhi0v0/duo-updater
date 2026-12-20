import json
import os
from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest.mock import patch

import ci_vendor_outages as gate


class VendorOutages(unittest.TestCase):
    def setUp(self):
        self.key = "vendor:example:nightly:arm64"
        self.now = gate.dt.datetime(2026, 12, 20, tzinfo=gate.dt.timezone.utc)
        self.entry = dict(lastSignature="httpStatus403", issueNumber=7,
                          consecutiveActionable=2, lastGoodAt="2026-12-19T00:00:00Z")
        self.report = dict(number=7, state="open", labels=[dict(name="recipe-broken")],
                           body=f"<!-- duo-verify-id: {self.key} -->\n\nReport")

    def check(self, paths=(), **changes):
        return gate.evidence({self.key: dict(self.entry, **changes)}, paths, self.now,
                             lambda number: self.report)

    def test_only_active_exact_issue(self):
        result = self.check([gate.RECIPES + "other.swift"])
        self.assertEqual(result["changedFamilies"], ["other"])
        self.assertEqual(result["reports"], {self.key: dict(issue=7, status=403, lastGood=1797638400)})
        for change in [dict(number=8), dict(state="closed"), dict(labels=[]), dict(pull_request={}),
                       dict(body=self.report["body"].replace("arm64", "x86_64"))]:
            with self.subTest(change=change), patch.dict(self.report, change):
                self.assertFalse(self.check())

    def test_lookup_failure_is_local_to_one_report(self):
        def lookup(number):
            if number == 8:
                raise subprocess.TimeoutExpired("gh", 12)
            return self.report

        other = {"vendor:other:stable": dict(self.entry, issueNumber=8)}
        valid = {self.key: self.entry}
        for entries in ({**other, **valid}, {**valid, **other}):
            result = gate.evidence(entries, [], self.now, lookup)
            self.assertEqual(list(result["reports"]), [self.key])

    def test_malformed_issue_cannot_discard_another_report(self):
        other = "vendor:other:stable"
        entries = {self.key: self.entry, other: dict(self.entry, issueNumber=8)}
        stub = dict(number=8, state="open", body=f"<!-- duo-verify-id: {other} -->\n")
        for bad in [None, [], stub, dict(stub, labels=[None, {}]),
                    dict(stub, labels=self.report["labels"], body=123)]:
            with self.subTest(response=bad):
                result = gate.evidence(entries, [], self.now, lambda n: self.report if n == 7 else bad)
                self.assertEqual(list(result["reports"]), [self.key])

    def test_expiry_recovery_and_non_http_failures(self):
        for change in [dict(lastGoodAt="2026-12-15T00:00:00Z"), dict(lastGoodAt="2026-12-21T00:00:00Z"),
                       dict(lastGoodAt=None), dict(lastSignature="installURLUnresolved"),
                       dict(lastSignature="httpStatus429"), dict(lastSignature="httpStatus503"),
                       dict(issueNumber=None), dict(closedAt="2026-12-19T00:00:00Z"),
                       dict(consecutiveActionable=0)]:
            with self.subTest(change=change):
                self.assertFalse(self.check(**change))
        self.assertTrue(self.check(lastGoodAt="2026-12-15T00:00:01Z"))

    def test_shared_changes_do_not_qualify(self):
        for path in [gate.BASELINE, gate.CORE + "DuoUpdaterCore/Sources/VendorProbeSource.swift",
                     gate.RECIPES + "AppRecipeIndex.swift", "DuoUpdaterCore/Package.swift"]:
            self.assertFalse(self.check([path]))

    def test_comparison_uses_the_actual_first_parent(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)

            def git(*args):
                return subprocess.check_output(["git", "-C", temp, "-c", "user.name=Test",
                    "-c", "user.email=test@example.invalid", "-c", "commit.gpgsign=false", *args], text=True).strip()

            git("init", "-q")
            baseline = root / gate.BASELINE
            baseline.parent.mkdir()
            baseline.write_text(json.dumps({"entries": {self.key: self.entry}}))
            git("add", ".")
            git("commit", "-qm", "baseline")
            base = git("rev-parse", "HEAD")
            git("switch", "-qc", "candidate")
            recipe = root / gate.RECIPES / "changed.swift"
            recipe.parent.mkdir(parents=True)
            recipe.write_text("edit")
            git("add", ".")
            git("commit", "-qm", "change")
            git("switch", "--detach", "-q", base)
            git("merge", "--no-ff", "-qm", "merge", "candidate")
            event = root / "event.json"
            event.write_text(json.dumps({"pull_request": {"base": {"sha": base}}, "before": base}))
            real = subprocess.check_output

            def run(command, **kwargs):
                return real(command, cwd=root, **kwargs)

            env = dict(GITHUB_EVENT_PATH=str(event), GITHUB_REPOSITORY=gate.REPO,
                       GITHUB_EVENT_NAME="pull_request", GITHUB_REF="refs/heads/main",
                       GITHUB_SHA=git("rev-parse", "HEAD"))
            with patch.dict(os.environ, env), patch.object(gate.subprocess, "check_output", side_effect=run), \
                    patch.object(gate, "evidence", return_value={"observed": True}) as observed:
                for kind in ("pull_request", "push"):
                    os.environ["GITHUB_EVENT_NAME"] = kind
                    self.assertTrue(gate.collect())
                    entries, files, _ = observed.call_args.args
                    self.assertEqual(entries, {self.key: self.entry})
                    self.assertIn(gate.RECIPES + "changed.swift", files)
                event.write_text(json.dumps({"before": "0" * 40}))
                self.assertFalse(gate.collect())
                os.environ["GITHUB_EVENT_NAME"] = "workflow_dispatch"
                self.assertFalse(gate.collect())


if __name__ == "__main__":
    unittest.main()
