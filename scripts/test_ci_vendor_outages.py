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

    def check(self, paths=(), read_blob=None, **changes):
        return gate.evidence({self.key: dict(self.entry, **changes)}, paths, self.now,
                             lambda number: self.report, read_blob=read_blob)

    def test_remap_by_marker_only_in_trusted_tracker(self):
        row = dict(self.report, number=21, user={"login": "jizhi0v0"},
                   repository_url="https://api.github.com/repos/" + gate.TRACKER)
        for edit in [{}, {"user": {"login": "outsider"}}, {"repository_url": "wrong"},
                     {"body": "missing marker"}, {"pull_request": {}}]:
            with patch.object(subprocess, "check_output", return_value=json.dumps([[dict(row, **edit)]])):
                result = gate.tracker_entries({self.key: self.entry})
                if edit:
                    self.assertFalse(result)
                else:
                    self.assertEqual(result[self.key]["issueNumber"], 21)
                    self.assertEqual(self.entry["issueNumber"], 7)

    def test_malformed_tracker_owner_does_not_discard_other_evidence(self):
        valid = dict(self.report, number=21, user={"login": "jizhi0v0"},
                     repository_url="https://api.github.com/repos/" + gate.TRACKER)
        invalid = [None, [], dict(valid, user=None), dict(valid, user=[])]
        with patch.object(subprocess, "check_output", return_value=json.dumps([invalid + [valid]])):
            self.assertEqual(gate.tracker_entries({self.key: self.entry})[self.key]["issueNumber"], 21)
        for bad in invalid:
            with patch.object(subprocess, "check_output", return_value=json.dumps(bad)):
                self.assertIsNone(gate.issue(21))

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

    def test_recipe_index_registration_edits_stay_scoped_to_changed_families(self):
        def render_index(entries, extra_header="", extra_footer=""):
            body = "\n".join(f"        {entry}" for entry in entries)
            return (
                f"import Foundation\n{extra_header}\n"
                f"public enum AppRecipeIndex {{\n"
                f"    public static let all: [AppRecipeSet] = [\n"
                f"{body}\n"
                f"    ]\n"
                f"}}\n{extra_footer}"
            )

        base_index = render_index(["alpha.set,", "jan_ai_app.set,"])
        # Adding a new family file + its registration line qualifies.
        added_index = render_index(["alpha.set,", "com_example_newapp.set,", "jan_ai_app.set,"])
        new_family_path = gate.RECIPES + "com-example-newapp.swift"
        blobs = {
            ("base", gate.INDEX): base_index,
            ("head", gate.INDEX): added_index,
            ("head", new_family_path): "import Foundation\n\nenum com_example_newapp {\n}\n",
        }
        result = self.check([gate.INDEX, new_family_path], read_blob=lambda r, p: blobs.get((r, p)))
        self.assertEqual(result["changedFamilies"], ["com-example-newapp"])
        self.assertEqual(list(result["reports"]), [self.key])

        # Non-matching enum name (e.g. cloud189 in 21cn-cloud-dist.swift) also qualifies when declared in the changed file.
        alias_index = render_index(["alpha.set,", "cloud189.set,", "jan_ai_app.set,"])
        alias_path = gate.RECIPES + "21cn-cloud-dist.swift"
        alias_blobs = {
            ("base", gate.INDEX): base_index,
            ("head", gate.INDEX): alias_index,
            ("head", alias_path): "enum cloud189 {\n}\n",
        }
        alias_result = self.check([gate.INDEX, alias_path], read_blob=lambda r, p: alias_blobs.get((r, p)))
        self.assertEqual(alias_result["changedFamilies"], ["21cn-cloud-dist"])

        # Removing a family file + its registration line qualifies.
        removed_index = render_index(["jan_ai_app.set,"])
        alpha_path = gate.RECIPES + "alpha.swift"
        rm_blobs = {
            ("base", gate.INDEX): base_index,
            ("head", gate.INDEX): removed_index,
            ("base", alpha_path): "enum alpha {\n}\n",
        }
        rm_result = self.check([gate.INDEX, alpha_path], read_blob=lambda r, p: rm_blobs.get((r, p)))
        self.assertEqual(rm_result["changedFamilies"], ["alpha"])

        # Reject touching an unrelated entry, duplicating an entry, editing outside `all`, or non-entry lines.
        bad_cases = [
            ("unowned removal", render_index(["alpha.set,"]), [gate.INDEX, new_family_path]),
            ("unowned addition", render_index(["alpha.set,", "jan_ai_app.set,", "other.set,"]), [gate.INDEX, new_family_path]),
            ("duplicate entry", render_index(["alpha.set,", "jan_ai_app.set,", "jan_ai_app.set,"]), [gate.INDEX, new_family_path]),
            ("header change", render_index(["alpha.set,", "com_example_newapp.set,", "jan_ai_app.set,"], extra_header="// note\n"), [gate.INDEX, new_family_path]),
            ("footer extension", render_index(["alpha.set,", "com_example_newapp.set,", "jan_ai_app.set,"], extra_footer="extension AppRecipeIndex {}\n"), [gate.INDEX, new_family_path]),
            ("comment inside all", render_index(["alpha.set,", "// comment", "com_example_newapp.set,", "jan_ai_app.set,"]), [gate.INDEX, new_family_path]),
            ("arbitrary expression", render_index(["alpha.set,", "com_example_newapp.makeSet(),", "jan_ai_app.set,"]), [gate.INDEX, new_family_path]),
        ]
        for label, bad_head, paths in bad_cases:
            with self.subTest(case=label):
                bad_blobs = dict(blobs)
                bad_blobs[("head", gate.INDEX)] = bad_head
                self.assertFalse(self.check(paths, read_blob=lambda r, p, b=bad_blobs: b.get((r, p))))

    def test_collect_allows_real_new_family_registration_merge(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)

            def git(*args):
                return subprocess.check_output(["git", "-C", temp, "-c", "user.name=Test",
                    "-c", "user.email=test@example.invalid", "-c", "commit.gpgsign=false", *args], text=True).strip()

            git("init", "-q")
            recent_good = (gate.dt.datetime.now(gate.dt.timezone.utc) - gate.dt.timedelta(days=1)).strftime("%Y-%m-%dT%H:%M:%SZ")
            (root / gate.BASELINE).parent.mkdir(parents=True)
            (root / gate.BASELINE).write_text(json.dumps({"entries": {self.key: dict(self.entry, lastGoodAt=recent_good)}}))
            index_file = root / gate.INDEX
            index_file.parent.mkdir(parents=True)
            index_file.write_text(
                "import Foundation\n\npublic enum AppRecipeIndex {\n"
                "    public static let all: [AppRecipeSet] = [\n"
                "        jan_ai_app.set,\n"
                "    ]\n}\n"
            )
            git("add", ".")
            git("commit", "-qm", "base")
            base = git("rev-parse", "HEAD")

            git("switch", "-qc", "onboard")
            (root / gate.RECIPES / "com-wonderassembly-compositor.swift").write_text(
                "import Foundation\n\nenum com_wonderassembly_compositor {\n}\n"
            )
            index_file.write_text(
                "import Foundation\n\npublic enum AppRecipeIndex {\n"
                "    public static let all: [AppRecipeSet] = [\n"
                "        com_wonderassembly_compositor.set,\n"
                "        jan_ai_app.set,\n"
                "    ]\n}\n"
            )
            git("add", ".")
            git("commit", "-qm", "onboard compositor")
            git("switch", "--detach", "-q", base)
            git("merge", "--no-ff", "-qm", "merge", "onboard")

            event = root / "event.json"
            event.write_text(json.dumps({"pull_request": {"base": {"sha": base}}}))
            real = subprocess.check_output

            def run(command, **kwargs):
                if command[:2] == ["gh", "api"]:
                    report = dict(self.report, user={"login": "jizhi0v0"},
                                  repository_url="https://api.github.com/repos/" + gate.TRACKER)
                    return json.dumps([[report]] if "--paginate" in command else report).encode()
                return real(command, cwd=root, **kwargs)

            env = dict(GITHUB_EVENT_PATH=str(event), GITHUB_REPOSITORY=gate.REPO,
                       GITHUB_EVENT_NAME="pull_request", GITHUB_REF="refs/heads/main",
                       GITHUB_SHA=git("rev-parse", "HEAD"))
            with patch.dict(os.environ, env), patch.object(gate.subprocess, "check_output", side_effect=run):
                result = gate.collect()
            self.assertEqual(result["changedFamilies"], ["com-wonderassembly-compositor"])
            self.assertEqual(list(result["reports"]), [self.key])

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
                    patch.object(gate, "tracker_entries", side_effect=lambda entries: entries), \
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
