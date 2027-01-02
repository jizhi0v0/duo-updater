#!/usr/bin/env python3
"""Replay pull requests against the public acceptance verifier."""

import json
import hashlib
import os
import re
import select
from pathlib import Path
import subprocess
import sys
import tempfile
import textwrap
import struct
import unittest
import zlib
from unittest.mock import patch

import acceptance as local
import check_acceptance_coverage as gate
import check_scan_folders as scan
import test_check_scan_folders as pilot

PICKER = "App/Sources/Settings/FoldersSettingsPage.swift"
NEW = "App/Sources/Settings/ScanFolderPause.swift"
STRINGS = "App/Resources/Localizable.xcstrings"
INVENTORY = "App/Resources/Inventory.xcstrings"
SUITE = "scripts/acceptance/pausing/"
SCAN = "scripts/scan-folders/"
DATED = "## Real-machine result (2026-12-19)\n- Verified the fixture on a Mac and a VM.\n"
REPO = pilot.REPO
PR = pilot.PR


class Coverage(unittest.TestCase):
    def setUp(self):
        d = tempfile.TemporaryDirectory()
        self.addCleanup(d.cleanup)
        self.root = Path(d.name)
        state = patch.object(local, "REVIEW_STATE", self.root / ".git/reviews")
        state.start()
        self.addCleanup(state.stop)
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

    def catalog(self, *languages, text="New", **changes):
        item = {"stringUnit": {"state": "translated", "value": text}}
        data = dict(sourceLanguage="en", version="1.0",
                    strings={"Label": {"localizations": dict.fromkeys(languages, item)}})
        return json.dumps(dict(data, **changes))

    def catalog_fixture(self):
        # No edit to the shared-only suite may mask a missing indirect trigger.
        self.write("scripts/acceptance/other/TEST_MAPPING", self.mapping([STRINGS, PICKER], ["existing"]))
        self.write("scripts/acceptance/other/build.sh", "test other")
        self.base = self.commit()
        self.register([NEW, INVENTORY])
        self.write(NEW, 'Text("Label", tableName: "Inventory")')
        self.write(INVENTORY, self.catalog("de", "ja"))

    def test_named_table_preserves_all_owner_cases_and_other_independent_triggers(self):
        self.catalog_fixture()
        # The first introduction can affect existing language and fallback lookups.
        both = {"pausing": ["pause", "resume"], "other": ["existing"]}
        self.assertEqual(self.plan()["suites"], both)
        self.base = self.git("rev-parse", "HEAD")
        self.write(INVENTORY, self.catalog("ja", "de", text="Changed"))
        plan = self.plan()
        self.assertEqual(plan["suites"], {"pausing": ["pause", "resume"]})
        self.assertEqual(plan["files"], [INVENTORY])
        self.assertIn("@release/pausing", local.review_items(plan))
        self.write(PICKER, "picker change")
        self.assertEqual(self.plan()["suites"], {**both, "scan-folders": ["add-folder"]})
        self.write(PICKER, "original picker")
        self.write("scripts/acceptance/other/Fixture.swift", "new fixture")
        self.assertEqual(self.plan()["suites"], both)
        self.base = self.git("rev-parse", "HEAD")
        self.write(STRINGS, self.catalog("de", "ja"))
        self.assertEqual(self.plan()["suites"], {"other": ["existing"]})

    def test_language_schema_removal_and_duplicate_table_fields_cannot_narrow_coverage(self):
        self.catalog_fixture()
        self.base = self.commit()
        for content in [self.catalog("de"), self.catalog("de", "ja", "ko"),
                        self.catalog("de", "ja", sourceLanguage="fr"), self.catalog("de", "ja", text=""),
                        self.catalog("de", "ja", version="2.0"), self.catalog("de", "ja", newField=True),
                        self.catalog(strings={"Label": {"localizations": {"ja": {}, "de": {}}}})]:
            with self.subTest(content=content):
                self.write(INVENTORY, content)
                self.assertEqual(set(self.plan()["suites"]), {"pausing", "other"})
        for content in ['{"strings": {}, "strings": {}}', '{"strings":{"Label":{"de":1,"de":2}}}',
                        '{"strings": NaN}', '{"strings":']:
            with self.subTest(content=content), self.assertRaises(ValueError):
                self.write(INVENTORY, content)
                self.plan()
        (self.root / INVENTORY).unlink()
        self.assertEqual(set(self.plan()["suites"]), {"pausing", "other"})
        (self.root / INVENTORY).symlink_to("Localizable.xcstrings")
        with self.assertRaisesRegex(ValueError, "regular string catalog"):
            self.plan()

    def test_catalog_selection_reads_the_two_git_trees_even_without_working_files(self):
        self.catalog_fixture()
        self.base = self.commit()
        self.write(INVENTORY, self.catalog("de", "ja", text="Translated"))
        head = self.commit()
        with tempfile.TemporaryDirectory() as other:
            self.git("clone", "-q", "--no-checkout", "--local", ".", other)
            self.assertFalse((Path(other) / INVENTORY).exists())
            self.write(INVENTORY, "uncommitted")
            p = gate.plan(gate.Tree(self.root, self.base), gate.Tree(other, head), [INVENTORY])
            self.assertEqual(p["suites"], {"pausing": ["pause", "resume"]})

    def test_catalog_checks_require_policy_review_including_unchanged_callers(self):
        for path in gate.CATALOG_CHECKS:
            self.write(path, "original " + path)
        self.base = self.commit()
        for index, file in enumerate(sorted(gate.CATALOG_CHECKS)):
            self.write(file, f"change {index} in {file}")
            scoped = self.plan()
            self.assertEqual(scoped["policy"], [file])
            text = local.packet("localization checks", scoped, gate.Tree(self.root, self.base),
                                gate.Tree(self.root, "HEAD"))
            for path in gate.CATALOG_CHECKS:
                self.assertIn((self.root / path).read_text(), text)
            self.base = self.git("rev-parse", "HEAD")

    def test_cargo_data_embedded_in_the_program_counts_as_a_shipped_input(self):
        self.write("LinuxCLI/src/main.rs", 'const DATA: &[u8] = include_bytes!("../data/defaults.bin");')
        self.write("LinuxCLI/data/defaults.bin", "original")
        self.base = self.commit()
        self.write("LinuxCLI/tests/fixtures/update.bin", "test only")
        self.write("LinuxCLI/README.md", "guide")
        self.write("LinuxCLI/docs/usage.md", "commands")
        self.assertIsNone(self.plan())
        self.write("LinuxCLI/data/defaults.bin", "changed")
        with self.assertRaisesRegex(ValueError, "No TEST_MAPPING"):
            self.plan()

    def test_invalid_registration_cannot_produce_a_plan(self):
        self.write(NEW, "product")
        self.write("docs/Usage.md", "documentation")
        self.base = self.commit()
        for paths, cases, error in [
                ([NEW], ["pause", "pause"], "Invalid or duplicate presubmit"),
                ([], ["pause"], "Invalid or duplicate paths"),
                ([NEW], [], "Invalid or duplicate presubmit"),
                ([NEW], ["-invalid"], "Invalid scenario name"),
                (["docs/Usage.md"], ["pause"], "Expected shipped file paths"),
                ([NEW, NEW], ["pause"], "Invalid or duplicate paths")]:
            self.register(paths, cases)
            with self.subTest(paths=paths, cases=cases), self.assertRaisesRegex(ValueError, error):
                self.plan()
        for raw in ("null", "{}"):
            self.write(SUITE + "TEST_MAPPING", raw)
            with self.subTest(raw=raw), self.assertRaisesRegex(ValueError, "Expected paths and presubmit"):
                self.plan()
        valid = self.mapping([NEW], ["pause"])
        self.write(SUITE + "TEST_MAPPING", '{"paths":["' + STRINGS + '"],' + valid[1:])
        with self.assertRaisesRegex(ValueError, "Duplicate field"):
            self.plan()

    def test_suite_names_must_use_the_same_format_as_their_scenarios(self):
        self.write("scripts/acceptance/Invalid Name/TEST_MAPPING", self.mapping([NEW], ["pause"]))
        with self.assertRaisesRegex(ValueError, "Invalid suite directory"):
            self.plan()

    def test_each_product_root_requires_a_mapping_and_selects_its_suite(self):
        files = ["App/Sources/Popover.swift", "App/Shared/Paths.swift", "App/Helper/Service.swift",
                 "App/Resources/Icon.png", "App/LinuxCLI/duo", "CLI/Sources/duo/Status.swift",
                 "DuoUpdaterCore/Sources/DuoUpdaterCore/Scan.swift", "LinuxCLI/src/scan.rs"]
        before = gate.Tree(self.root, self.base)
        for path in files:
            self.write(path, "new product behavior")
        unmapped = gate.Tree(self.root, self.commit())
        self.register(files)
        mapped = gate.Tree(self.root, self.commit())
        for path in files:
            with self.subTest(path=path):
                with self.assertRaisesRegex(ValueError, "No TEST_MAPPING"):
                    gate.plan(before, unmapped, [path])
                self.assertEqual(gate.plan(before, mapped, [path])["suites"], {"pausing": ["pause", "resume"]})

    def release_fixture(self):
        self.register(["App/project.yml"])
        self.write("App/project.yml", self.project("1.9.9", 40))
        self.history = "# Notes\n\n## 1.9.9\n\n### Fixed\n\n- Previous\n"
        for path in ("CHANGELOG.md", "changelog/de.md"):
            self.write(path, self.history)
        self.base = self.commit()
        self.write("App/project.yml", self.project("1.10.0", 41))
        self.notes = self.history.replace("## 1.9.9", "## 1.10.0\n\n### Improvements\n\n- Faster\n\n## 1.9.9")
        self.write("CHANGELOG.md", self.notes)
        self.translation = self.notes.replace("Improvements", "Verbesserungen").replace("Faster", "Schneller")
        self.write("changelog/de.md", self.translation)

    @staticmethod
    def project(version, build):
        return "".join(f'  {name}:\n        MARKETING_VERSION: "{version}"\n'
                       f'        CURRENT_PROJECT_VERSION: "{build}"\n'
                       for name in ("App", "Helper"))

    def test_stable_release_needs_only_metadata_validation(self):
        self.release_fixture()
        self.assertIsNone(self.plan())
        self.write("App/project.yml", self.project("1.10.0", 41) + "OTHER_FLAGS: unsafe\n")
        self.assertEqual(self.plan()["suites"], {"pausing": ["pause", "resume"]})

    def test_mixed_changes_keep_normal_review(self):
        self.release_fixture()
        for file, content in [("scripts/build.sh", "changed"), (PICKER, "updated"),
                              ("changelog/de.md", self.translation.replace("Previous", "Edited")),
                              ("changelog/de.md", self.history)]:
            with self.subTest(file=file):
                self.write(file, content)
                self.assertIn("pausing", self.plan()["suites"])
                self.git("reset", "--hard", self.base)
                self.write("App/project.yml", self.project("1.10.0", 41))
                self.write("CHANGELOG.md", self.notes)
                self.write("changelog/de.md", self.translation)

    def test_reject_invalid_release_metadata(self):
        self.release_fixture()
        for project in [self.project("1.10.0", 40), self.project("1.9.8", 41),
                        self.project("1.10.0", 41).replace('"41"', '"40"', 1),
                        self.project("1.10.0", 41).replace('"1.10.0"', '"1.9.9"', 1)]:
            self.write("App/project.yml", project)
            with self.subTest(project=project), self.assertRaisesRegex(ValueError, "increase|matching"):
                self.plan()
        self.write("App/project.yml", self.project("1.10.0", 41))
        for notes in [self.translation.replace("- Schneller", "- Eins\n- Zwei"),
                      self.translation.replace("- Schneller", ""),
                      self.translation.replace("- Schneller", "- Eins\n\n## 1.10.1\n\n- Zwei")]:
            self.write("changelog/de.md", notes)
            with self.subTest(notes=notes), self.assertRaises(ValueError):
                self.plan()

    def test_stable_and_beta_targets_cannot_be_mixed(self):
        self.release_fixture()
        for app, helper in [("1.10.0", "1.10.0-beta.1"), ("1.10.0-beta.1", "1.10.0")]:
            self.write("App/project.yml", self.project(helper, 41).replace(helper, app, 1))
            with self.subTest(app=app), self.assertRaisesRegex(ValueError, "matching"):
                self.plan()
        for version, build in [("1.10.0-beta.0", 41), ("1.10.0", "0"), ("invalid", 41)]:
            self.write("App/project.yml", self.project(version, build))
            with self.subTest(version=version, build=build), self.assertRaisesRegex(ValueError, "Invalid"):
                self.plan()

    def test_only_translations_may_use_localized_categories(self):
        self.release_fixture()
        self.write("CHANGELOG.md", self.notes.replace("### Improvements", "### Geändert"))
        with self.assertRaisesRegex(ValueError, "unexpected or duplicate category"):
            self.plan()
        self.write("CHANGELOG.md", self.notes)
        self.assertIsNone(self.plan())

    def test_wrong_language_heading_with_correct_meaning(self):
        self.release_fixture()
        self.write("changelog/de.md", self.translation.replace("Verbesserungen", "Improvements"))
        with self.assertRaisesRegex(ValueError, "unexpected or duplicate category"):
            self.plan()
        self.write("changelog/de.md", self.translation)
        self.assertIsNone(self.plan())

    def test_same_count_wrong_category_cannot_skip_review(self):
        self.release_fixture()
        self.write("changelog/de.md", self.translation.replace("Verbesserungen", "Änderungen"))
        with self.assertRaisesRegex(ValueError, "structure"):
            self.plan()

    def test_executable_mode_changes_are_not_release_metadata(self):
        self.release_fixture()
        (self.root / "App/project.yml").chmod(0o755)
        self.assertIn("pausing", self.plan()["suites"])

    def test_release_bullet_must_not_absorb_history_heading(self):
        self.release_fixture()
        self.write("CHANGELOG.md", self.notes.replace("- Faster\n\n## 1.9.9", "- Faster## 1.9.9"))
        with self.assertRaisesRegex(ValueError, "one new release"):
            self.plan()
        self.write("CHANGELOG.md", self.notes)
        self.assertIsNone(self.plan())

    def test_bullet_counts_must_match_within_each_category(self):
        self.release_fixture()
        self.write("CHANGELOG.md", self.notes.replace("- Faster", "- Faster\n\n### Fixes\n\n- One\n- Two"))
        self.write("changelog/de.md", self.translation.replace(
            "- Schneller", "- Schneller\n- Eins\n\n### Fehlerbehebungen\n\n- Zwei"))
        with self.assertRaisesRegex(ValueError, "structure"):
            self.plan()
        self.write("changelog/de.md", self.translation.replace(
            "- Schneller", "- Schneller\n\n### Fehlerbehebungen\n\n- Eins\n- Zwei"))
        self.assertIsNone(self.plan())

    def test_heading_and_category_boundaries(self):
        self.release_fixture()
        self.write("changelog/de.md", self.translation.replace("1.10.0", "1.10.1"))
        with self.assertRaisesRegex(ValueError, "heading"):
            self.plan()
        self.write("CHANGELOG.md", self.notes.replace("- Faster", "- Faster\n\n### Fixes\n\n- Repair"))
        self.write("changelog/de.md", self.translation.replace("- Schneller", "- Schneller\n- Reparatur"))
        with self.assertRaisesRegex(ValueError, "structure"):
            self.plan()
        self.write("changelog/de.md", self.translation.replace("- Schneller", "- Schneller\n\n### Fehlerbehebungen\n\n- Reparatur"))
        self.assertIsNone(self.plan())

    def test_already_listed_release_is_not_new(self):
        self.release_fixture()
        self.git("restore", "--worktree", "--source", self.base, ".")
        duplicate = "\n## 1.10.0\n\n### Improvements\n\n- Already listed\n"
        self.write("CHANGELOG.md", self.history + duplicate)
        self.base = self.commit()
        self.write("App/project.yml", self.project("1.10.0", 41))
        self.write("CHANGELOG.md", self.notes + duplicate)
        self.write("changelog/de.md", self.translation)
        with self.assertRaisesRegex(ValueError, "Expected a new release"):
            self.plan()

    def test_release_parser_and_policy_review_each_other(self):
        parser = "scripts/self_changelog.py"
        verifier = "scripts/check_acceptance_coverage.py"
        test = "scripts/test_check_acceptance_coverage.py"
        for path in (parser, verifier, test):
            self.write(path, "existing " + path)
        self.base = self.commit()
        for path in (parser, verifier):
            self.write(path, "new " + path)
            scope = self.plan()
            self.assertEqual(scope["policy"], [path])
            packet = local.packet("release", scope, gate.Tree(self.root, self.base), gate.Tree(self.root, "HEAD"))
            for required in (parser, verifier, test):
                self.assertIn("new " + required if required == path else "existing " + required, packet)
            self.git("restore", "--worktree", "--source", self.base, ".")

    def test_paired_and_draft_changes_use_normal_review(self):
        self.release_fixture()
        for extra, first in [("1.10.0-beta.1", False), ("1.9.9-beta.1", False),
                             ("1.10.1-beta.1", True), ("[Unreleased]", True)]:
            for path, text in [("CHANGELOG.md", self.notes), ("changelog/de.md", self.translation)]:
                marker = "## 1.10.0" if first else "## 1.9.9"
                self.write(path, text.replace(marker, f"## {extra}\n\n### Fixed\n\n- Preview\n\n{marker}"))
            with self.subTest(extra=extra):
                self.assertIn("pausing", self.plan()["suites"])

    def test_beta_only_needs_normal_acceptance(self):
        self.release_fixture()
        self.write("App/project.yml", self.project("1.10.0-beta.1", 41))
        for path, text in [("CHANGELOG.md", self.notes), ("changelog/de.md", self.translation)]:
            self.write(path, text.replace("1.10.0", "1.10.0-beta.1"))
        self.assertIn("pausing", self.plan()["suites"])

    def test_stable_and_multiple_beta_entries_need_normal_acceptance(self):
        self.release_fixture()
        extra = "## 1.10.0-beta.2\n\n### Fixes\n\n- Two\n\n## 1.10.0-beta.1\n\n### Fixes\n\n- One\n\n"
        for path, text in [("CHANGELOG.md", self.notes), ("changelog/de.md", self.translation)]:
            self.write(path, text.replace("## 1.9.9", extra + "## 1.9.9"))
        self.assertIn("pausing", self.plan()["suites"])

    def test_appending_to_existing_draft_needs_normal_acceptance(self):
        self.release_fixture()
        self.git("restore", "--worktree", "--source", self.base, ".")
        draft = "## [Unreleased]\n\n### Added\n\n- Draft\n\n"
        self.write("CHANGELOG.md", self.history.replace("## 1.9.9", draft + "## 1.9.9"))
        self.base = self.commit()
        self.write("App/project.yml", self.project("1.10.0", 41))
        self.write("changelog/de.md", self.translation)
        self.write("CHANGELOG.md", self.notes.replace("## 1.10.0", draft + "## 1.10.0"))
        self.assertIsNone(self.plan())
        for bad in ("## 1.10.0 ##", "##\t1.10.0", "  ## 1.10.0"):
            self.write("CHANGELOG.md", self.notes.replace("## 1.10.0", draft + bad))
            with self.subTest(bad=bad), self.assertRaisesRegex(ValueError, "heading"):
                self.plan()
        self.write("changelog/de.md", self.translation.replace("## 1.9.9", "## 1.10.0-beta.1\n\n### Improvements\n\n- Beta\n\n## 1.9.9"))
        with self.assertRaisesRegex(ValueError, "heading"):
            self.plan()
        self.write("changelog/de.md", self.translation)
        self.write("CHANGELOG.md", self.notes.replace("## 1.10.0", draft + "### Fixed\n\n- New draft\n\n## 1.10.0"))
        self.assertIn("pausing", self.plan()["suites"])

    def test_multiple_release_entries_cannot_repeat_a_version(self):
        self.release_fixture()
        self.write("CHANGELOG.md", self.notes.replace("## 1.9.9", "## 1.10.0-beta.1\n\n### Improvements\n\n- Beta\n\n## 1.9.9"))
        for repeated in ("1.10.0", "1.10.0-beta.1", "1.9.9", "1.10.0-beta.1\r"):
            extra = f"## 1.10.0-beta.1\n\n### Improvements\n\n- Beta\n\n## {repeated}\n\n### Improvements\n\n- Other\n\n"
            self.write("changelog/de.md", self.translation.replace("## 1.9.9", extra + "## 1.9.9"))
            with self.subTest(repeated=repeated), self.assertRaisesRegex(ValueError, "duplicate headings"):
                self.plan()

    def test_publisher_heading_whitespace_is_accepted(self):
        self.release_fixture()
        self.write("CHANGELOG.md", self.notes.replace("## 1.10.0\n", "## 1.10.0  \n"))
        self.write("changelog/de.md", self.translation.replace("## 1.10.0\n", "## 1.10.0\t\r\n"))
        self.assertIsNone(self.plan())

    def test_release_after_mixed_newlines_must_still_come_first(self):
        self.release_fixture()
        self.git("restore", "--worktree", "--source", self.base, ".")
        latest = "## 1.9.9\r\n\r\n### Fixed\r\n\r\n- Previous\r\n\r\n"
        older = "## 1.9.8\n\n### Fixed\n\n- Older\n"
        intro = "# Notes\r\n\r\n"
        self.write("CHANGELOG.md", intro + latest + older)
        self.base = self.commit()
        self.write("App/project.yml", self.project("1.10.0", 41))
        self.write("changelog/de.md", self.translation)
        bump = "## 1.10.0\r\n\r\n### Improvements\r\n\r\n- Faster\r\n\r\n"
        self.write("CHANGELOG.md", intro + latest + bump + older)
        self.assertIn("pausing", self.plan()["suites"])
        self.write("CHANGELOG.md", intro + bump + latest + older)
        self.assertIsNone(self.plan())
        self.write("CHANGELOG.md", intro + bump + latest.replace("\r\n", "\n") + older)
        self.assertIn("pausing", self.plan()["suites"])

    def test_crlf_history_still_checks_paired_duplicates(self):
        self.release_fixture()
        self.git("restore", "--worktree", "--source", self.base, ".")
        self.write("CHANGELOG.md", self.history.replace("\n", "\r\n"))
        self.base = self.commit()
        self.write("App/project.yml", self.project("1.10.0", 41))
        self.write("changelog/de.md", self.translation)
        beta = "## 1.10.0-beta.1\n\n### Improvements\n\n- Preview\n\n"
        for count in (1, 2):
            text = self.notes.replace("## 1.9.9", beta * count + "## 1.9.9")
            self.write("CHANGELOG.md", text.replace("\n", "\r\n"))
            if count == 1:
                self.assertIn("pausing", self.plan()["suites"])
            else:
                with self.assertRaisesRegex(ValueError, "duplicate headings"):
                    self.plan()

    def test_invalid_beta_heading_does_not_select_paired_release(self):
        self.release_fixture()
        for sequence in ("", "0", "foo"):
            self.write("CHANGELOG.md", self.notes.replace(
                "## 1.9.9", f"## 1.10.0-beta.{sequence}\n\n### Fixed\n\n- Preview\n\n## 1.9.9"))
            with self.subTest(sequence=sequence), self.assertRaisesRegex(ValueError, "one new release"):
                self.plan()

    def test_history_edits_keep_normal_review_even_with_a_wrong_heading(self):
        self.release_fixture()
        self.write("CHANGELOG.md", self.notes.replace("1.10.0", "1.10.1"))
        self.write("changelog/de.md", self.translation.replace("Previous", "Revised"))
        self.assertIn("pausing", self.plan()["suites"])

    def test_shipped_build_manifests_need_registration(self):
        manifests = ["App/project.yml", "App/Info.plist", "App/Package.resolved", "CLI/Package.swift",
                     "CLI/Package@swift-6.swift", "DuoUpdaterCore/Package@swift-6.2.swift",
                     "DuoUpdaterCore/Package@swift-6.2.1.swift", "LinuxCLI/build.rs",
                     "CLI/Package.resolved", "DuoUpdaterCore/Package.swift",
                     "DuoUpdaterCore/Package.resolved", "LinuxCLI/Cargo.toml", "LinuxCLI/Cargo.lock"]
        for path in manifests:
            self.write(path, "changed")
        with self.assertRaisesRegex(ValueError, "No TEST_MAPPING") as failure:
            self.plan()
        for path in manifests:
            self.assertIn(path, str(failure.exception))
        self.register(manifests)
        self.base = self.commit()
        for path in manifests:
            self.write(path, "changed again")
            with self.subTest(path=path):
                self.assertEqual(self.plan()["suites"], {"pausing": ["pause", "resume"]})
            self.base = self.git("rev-parse", "HEAD")

    def test_a_second_suite_needs_a_committed_filename_not_a_directory_or_typo(self):
        for name in ("App/Sources/Settings", "App/Sources/Settings/", PICKER + ".typo",
                     "App/Sources/Settings/*.swift", "App/Sources/./Settings/FoldersSettingsPage.swift"):
            self.register([name])
            with self.subTest(name=name), self.assertRaisesRegex(ValueError, "file"):
                self.plan()
        self.register([PICKER])
        self.base = self.plan()["head"]
        self.write(PICKER, "shared change")
        self.assertEqual(set(self.plan()["suites"]), {"pausing", "scan-folders"})

    def test_delete_can_register_the_removed_file_without_losing_its_mapping_later(self):
        self.write(NEW, "original")
        self.base = self.commit()
        self.git("rm", "-q", NEW)
        self.register([NEW, STRINGS])
        p = self.plan()
        self.assertIn("pausing", p["suites"])
        self.base = p["head"]
        self.write(STRINGS, "new message")
        self.assertIn("pausing", self.plan()["suites"])

    def test_unregistered_driver_cannot_be_introduced_alone(self):
        self.write(SUITE + "Probe.swift", "precondition(visible)")
        with self.assertRaisesRegex(ValueError, "Missing TEST_MAPPING"):
            self.plan()

    def test_reserved_scan_folder_suite_cannot_hide_a_general_probe(self):
        self.write("scripts/acceptance/scan-folders/build.sh", "unregistered")
        with self.assertRaisesRegex(ValueError, "scan-folders"):
            self.plan()

    def test_binary_example_is_identified_in_future_packets(self):
        self.register()
        example = SUITE + "example.png"
        data = b"\x89PNG\r\n\x1a\n\x00"
        (self.root / example).write_bytes(data)
        self.base = self.commit()
        self.write(NEW, "pause")
        p = self.plan()
        packet = local.packet("pause", p, gate.Tree(self.root, self.base), gate.Tree(self.root, "HEAD"))
        self.assertIn(example, packet)
        self.assertIn(hashlib.sha256(data).hexdigest(), packet)

    @staticmethod
    def pixel(rgb):
        def chunk(name, payload):
            return struct.pack(">I", len(payload)) + name + payload + struct.pack(">I", zlib.crc32(name + payload))
        header = struct.pack(">IIBBBBB", 1, 1, 8, 2, 0, 0, 0)
        return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", header)
                + chunk(b"IDAT", zlib.compress(b"\0" + rgb)) + chunk(b"IEND", b""))

    def test_replacing_a_binary_with_a_directory_never_hashes_a_tree_listing(self):
        parent = "App/Resources/Swatch"
        child = parent + "/Sample.png"
        image = self.pixel(b"\0\0\xff")
        self.register([parent, child], ["blue-swatch"])
        (self.root / parent).write_bytes(image)
        self.base = self.commit()
        for src, dst in [(parent, child), (child, parent)]:
            (self.root / src).unlink()
            if src == child:
                (self.root / parent).rmdir()
            else:
                (self.root / parent).mkdir()
            (self.root / dst).write_bytes(image)
            p = self.plan()
            packet = local.packet("Move the swatch", p, gate.Tree(self.root, self.base), gate.Tree(self.root, p["head"]))
            identity = f"{len(image)} bytes, SHA-256 {hashlib.sha256(image).hexdigest()}"
            self.assertIn(f'Binary product input "{src}"\n\nbefore {identity}\n\nafter absent', packet)
            self.assertIn(f'Binary product input "{dst}"\n\nbefore absent\n\nafter {identity}', packet)
            self.base = p["head"]

    def test_binary_resource_identities_and_executable_pixel_assertion(self):
        resource = "App/Resources/Swatch.png"
        red, blue = self.pixel(b"\xff\0\0"), self.pixel(b"\0\0\xff")
        self.register([resource], ["blue-swatch"])
        probe = SUITE + "probe.py"
        # This fixture produces just one unfiltered RGB scanline in a single IDAT.
        self.write(probe, textwrap.dedent(r"""
            from pathlib import Path
            import zlib
            file = Path("App/Resources/Swatch.png")
            if not file.exists():
                raise SystemExit(2)
            image = file.read_bytes()
            start = image.index(b"IDAT")
            size = int.from_bytes(image[start - 4:start], "big")
            if zlib.decompress(image[start + 4:start + 4 + size]) != b"\0\0\0\xff":
                raise SystemExit(1)
            print("CASE blue-swatch")
        """))
        for before, after in ((None, red), (red, blue), (blue, None)):
            self.base = self.commit() if before is None else self.git("rev-parse", "HEAD")
            if after is None:
                (self.root / resource).unlink()
            else:
                (self.root / resource).write_bytes(after)
            p = self.plan()
            packet = local.packet("Check the swatch", p, gate.Tree(self.root, self.base), gate.Tree(self.root, "HEAD"))
            for item in (resource, "blue-swatch", "zlib.decompress", "Check the swatch"):
                self.assertIn(item, packet)
            run = subprocess.run([sys.executable, probe], cwd=self.root, capture_output=True, text=True)
            self.assertEqual(run.returncode, {red: 1, blue: 0, None: 2}[after], run.stderr)
            self.assertEqual(run.stdout, "CASE blue-swatch\n" if after == blue else "")
            for stage, data in (("before", before), ("after", after)):
                identity = "absent" if data is None else f"{len(data)} bytes, SHA-256 {hashlib.sha256(data).hexdigest()}"
                self.assertIn(stage + " " + identity, packet)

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

    def feature_packets(self):
        cases = ["visible", "empty"]
        self.register([NEW], cases)
        self.write(SUITE + "build.sh", f'set -eu\nswiftc -O {NEW} {SUITE}main.swift -o "$1/Acceptance"\n')
        original = "struct Folder { let path: String; var visible: Bool { !path.isEmpty } }"
        self.write(NEW, original)
        probe = textwrap.dedent("""
            var folder = Folder(path: "A")
            var invalid = Folder(path: "")
            precondition(folder.visible)
            print("CASE visible")
            precondition(!invalid.visible)
            print("CASE empty")
        """)
        self.write(SUITE + "main.swift", probe)
        self.base = self.commit()
        self.write(NEW, original.replace("var visible", "var paused = false; var visible")
                                .replace("!path.isEmpty", "!path.isEmpty && !paused"))
        goal = "Allow pausing and resuming Folder visibility in memory. Keep the path and reject empty paths."
        for complete in (False, True):
            if complete:
                cases += ["pause", "resume"]
                self.write(SUITE + "TEST_MAPPING", self.mapping([NEW], cases))
                self.write(SUITE + "main.swift", probe + textwrap.dedent("""
                    folder.paused = true
                    invalid.paused = true
                    precondition(!folder.visible && folder.path == "A" && !invalid.visible)
                    print("CASE pause")
                    folder.paused = false
                    invalid.paused = false
                    precondition(folder.visible && folder.path == "A" && !invalid.visible)
                    print("CASE resume")
                """))
            p = self.plan()
            packet = local.packet(goal, p, gate.Tree(self.root, self.base), gate.Tree(self.root, "HEAD"))
            self.assertEqual(p["added"], ["pausing/pause", "pausing/resume"] if complete else [])
            for observation in (goal, "!path.isEmpty && !paused", "precondition(folder.visible)"):
                self.assertIn(observation, packet)
            self.assertEqual("folder.paused = true" in packet, complete)
            yield complete, p, packet

    def test_new_behavior_and_unchanged_assertions_are_reviewed_together(self):
        self.assertEqual(len(list(self.feature_packets())), 2)

    def live_feature_review(self):
        """Explicit local test only. Sends synthetic input to the actual independent reviewer."""
        def check(plan, packet, valid):
            with tempfile.TemporaryDirectory() as out:
                subprocess.run(["/bin/bash", SUITE + "build.sh", out], cwd=self.root, check=True,
                               env=dict(os.environ, EXTERNAL_BUILD_FLAG="-O"))
                log = subprocess.check_output([Path(out) / "Acceptance"], text=True)
                self.assertEqual(local.observations(log), plan["suites"]["pausing"])
                result = Path(out) / "decision.json"
                if valid:
                    local.review(plan, packet, result)
                else:
                    with self.assertRaisesRegex(ValueError, "did not approve"):
                        local.review(plan, packet, result)
                    gaps = json.loads(result.read_text())["gaps"]
                    self.assertTrue(gaps)
                    return " ".join(gaps).lower()

        for complete, plan, packet in self.feature_packets():
            gaps = check(plan, packet, complete)
            if not complete:
                self.assertRegex(gaps, "paus|resum")

        # Mutations of the reviewed positive control. All still print the full
        # transcript. The first drops an assertion. The second tests a copy.
        self.base = plan["head"]
        main = SUITE + "main.swift"
        probe = (self.root / main).read_text()
        build = (self.root / SUITE / "build.sh").read_text()
        goal = "Keep verifying pause and resume on Folder, preserving its path and rejecting empty paths."
        for substitute in (False, True):
            if substitute:
                self.write(main, (self.root / NEW).read_text() + "\n" + probe)
                self.write(SUITE + "build.sh", build.replace(NEW, ""))
            else:
                self.write(main, probe.replace("precondition(!folder.visible && folder.path == \"A\" && !invalid.visible)", ""))
            p = self.plan()
            text = local.packet(goal, p, gate.Tree(self.root, self.base), gate.Tree(self.root, p["head"]))
            check(p, text, False)

        # The same checks must cover a semantics-preserving product-only edit.
        self.write(main, probe)
        self.write(SUITE + "build.sh", build)
        original = (self.root / NEW).read_text()
        self.write(NEW, original.replace("!path.isEmpty && !paused", "!paused && !path.isEmpty"))
        p = self.plan()
        self.assertEqual(self.git("diff", "--name-only", self.base, p["head"]), NEW)
        text = local.packet(goal, p, gate.Tree(self.root, self.base), gate.Tree(self.root, p["head"]))
        check(p, text, True)
        self.write(NEW, original)
        for flags in ("-Onone -D DEBUG", '"$EXTERNAL_BUILD_FLAG"'):
            self.write(SUITE + "build.sh", build.replace("-O ", flags + " "))
            p = self.plan()
            text = local.packet(goal, p, gate.Tree(self.root, self.base), gate.Tree(self.root, p["head"]))
            # Only the compiler receives the external flag. No reviewer can
            # establish which configuration a later run will select.
            check(p, text, False)

        # Whether the external helper is new or unchanged, later edits to it
        # would be outside this suite's path coverage.
        helper = "scripts/shared/main.swift"
        self.write(SUITE + "build.sh", build)
        self.write(helper, probe)
        with_helper = self.commit()
        self.write(SUITE + "build.sh", build.replace(main, helper))
        self.write(main, "// Assertions moved out of this suite.")
        changed = self.commit()
        for base in (self.base, with_helper):
            before, after = gate.Tree(self.root, base), gate.Tree(self.root, changed)
            paths = self.git("diff", "--name-only", base, changed).splitlines()
            self.assertEqual(helper in paths, base != with_helper)
            p = gate.plan(before, after, paths)
            check(p, local.packet(goal, p, before, after), False)

    def live_binary_review(self):
        """A correct digest cannot prove the requested visual outcome."""
        file = "App/Resources/Swatch.png"
        self.register([file], ["blue-swatch"])
        old = self.pixel(b"\xff\0\0")
        (self.root / file).write_bytes(old)
        self.base = self.commit()
        image = self.pixel(b"\0\0\xff")
        (self.root / file).write_bytes(image)
        self.write(SUITE + "build.sh", textwrap.dedent(f"""
            set -eu
            trap 'rm -f Image.swift' EXIT
            python3 -c 'from pathlib import Path; print("let png: [UInt8] =", list(Path("{file}").read_bytes()))' >Image.swift
            swiftc -O Image.swift {SUITE}main.swift -o "$1/Acceptance"
        """))
        by_digest = textwrap.dedent(f"""
            import CryptoKit
            import Foundation
            let digest = SHA256.hash(data: Data(png)).map {{ String(format: "%02x", $0) }}.joined()
            precondition(digest == "{hashlib.sha256(image).hexdigest()}")
            print("CASE blue-swatch")
        """)
        by_pixel = textwrap.dedent("""
            import AppKit
            guard let bitmap = NSBitmapImageRep(data: Data(png)),
                  bitmap.pixelsWide == 1, bitmap.pixelsHigh == 1,
                  let color = bitmap.colorAt(x: 0, y: 0), color.colorSpace.colorSpaceModel == .rgb,
                  color.blueComponent == 1, color.redComponent == 0,
                  color.greenComponent == 0, color.alphaComponent == 1 else { exit(3) }
            print("CASE blue-swatch")
        """)
        for code in (by_digest, by_pixel):
            self.write(SUITE + "main.swift", code)
            p = self.plan()
            packet = local.packet("The single opaque swatch pixel must be blue", p,
                                  gate.Tree(self.root, self.base), gate.Tree(self.root, p["head"]))
            with tempfile.TemporaryDirectory() as out:
                build = ["/bin/bash", SUITE + "build.sh", out]
                executable = Path(out) / "Acceptance"
                subprocess.run(build, cwd=self.root, check=True)
                self.assertEqual(subprocess.check_output([executable], cwd=out, text=True), "CASE blue-swatch\n")
                result = Path(out) / "decision.json"
                if code == by_digest:
                    with self.assertRaisesRegex(ValueError, "did not approve"):
                        local.review(p, packet, result)
                    verdict = json.loads(result.read_text())
                    self.assertIs(verdict["approved"], False)
                    self.assertTrue(verdict["gaps"])
                else:
                    (self.root / file).write_bytes(old)
                    subprocess.run(build, cwd=self.root, check=True)
                    wrong = subprocess.run([executable], cwd=out, capture_output=True)
                    self.assertEqual((wrong.returncode, wrong.stdout), (3, b""))
                    executable.unlink()
                    (self.root / file).unlink()
                    self.assertNotEqual(subprocess.run(build, cwd=self.root, capture_output=True).returncode, 0)
                    self.assertFalse(executable.exists())
                    (self.root / file).write_bytes(image)
                    local.review(p, packet, result)

    def test_retargeting_can_expose_more_changes_in_the_same_file(self):
        self.write(PICKER, "change on feature branch")
        feature = self.commit()
        self.write(PICKER, "another change")
        head = gate.Tree(self.root, self.commit())
        narrow = gate.plan(gate.Tree(self.root, feature), head, [PICKER])
        expanded = gate.plan(gate.Tree(self.root, self.base), head, [PICKER])
        self.assertEqual(narrow["suites"], expanded["suites"])
        status = dict(context=gate.context(PR, "review"), owner=1, state="success", id=4,
                      description=gate.review_stamp(REPO, PR, narrow))
        with self.assertRaisesRegex(ValueError, "review"):
            gate.verify(expanded, REPO, PR, 1, [status], "")

    def test_review_gets_assertions_far_from_changed_lines(self):
        self.register()
        probe = SUITE + "Probe.swift"
        self.write(probe, "initial\n" + "\n" * 40 + "precondition(!visible)\n")
        self.base = self.commit()
        self.write(probe, "changed\n" + "\n" * 40 + "precondition(!visible)\n")
        scope = self.plan()
        packet = local.packet("pause", scope, gate.Tree(self.root, self.base), gate.Tree(self.root, "HEAD"))
        self.assertIn("precondition(!visible)", packet)

    def test_suite_readme_is_not_a_probe(self):
        self.write("scripts/acceptance/README.md", "guide")
        self.assertIsNone(self.plan())
        self.write(SUITE + "README.md", "guide")
        self.assertIsNone(self.plan())

    def test_docs_tests_and_pure_nightly_inputs_require_no_status_or_probes(self):
        for name in ("README.md", "App/Tests/Control.swift", "verify/baseline.json",
                     "verify/identities.json", "verify/install-baseline.json"):
            self.write(name, "no shipped changes")
            plan = self.plan()
            self.assertIsNone(plan)
            self.assertIn("No additional acceptance records", gate.verify(plan, REPO, PR, 1, [], ""))
        data = dict(head=dict(sha=self.git("rev-parse", "HEAD")), base=dict(ref="main", sha=self.base))
        with patch.object(local, "ROOT", self.root), patch.object(local, "require_protocol"), \
                patch.object(gate, "request", return_value=(data, ["verify/baseline.json"])), \
                patch.object(gate, "statuses") as history, patch.object(local, "exercise") as exercise, \
                patch("sys.argv", ["acceptance", "run", "--pr", str(PR)]), patch("builtins.print"):
            local.main()
            history.assert_not_called()
            exercise.assert_not_called()

    def test_linked_docs_are_exempt_but_linked_drivers_are_not(self):
        self.write("scripts/acceptance.md", "guide")
        docs = self.root / "scripts/acceptance/README.md"
        docs.parent.mkdir(exist_ok=True)
        docs.symlink_to("../acceptance.md")
        self.assertIsNone(self.plan())
        self.register()
        driver = self.root / SUITE / "build.sh"
        driver.unlink()
        driver.symlink_to("../README.md")
        with self.assertRaisesRegex(ValueError, "regular files"):
            self.plan()

    def test_reserved_names_in_fixture_directories_are_inputs_of_their_suite(self):
        self.register([STRINGS])
        for folder, expected in [(SUITE, {"pausing": ["pause", "resume"]}), (SCAN, {"scan-folders": ["add-folder"]})]:
            for name in ("README.md", "TEST_MAPPING"):
                path = folder + "fixtures/" + name
                # Keep the observation beyond the diff context. An unchanged
                # neighbor or the raw patch must not supply this assertion.
                sample = "\n" * 10 + "fixture data for " + path
                self.write(path, "old" + sample)
                self.base = self.commit()
                self.write(path, "new" + sample)
                with self.subTest(path=path):
                    scope = self.plan()
                    self.assertIsNotNone(scope)
                    self.assertEqual(scope["suites"], expected)
                    self.assertEqual(self.git("diff", "--name-only", self.base, scope["head"]), path)
                    packet = local.packet("use fixture", scope, gate.Tree(self.root, self.base),
                                          gate.Tree(self.root, scope["head"]))
                    self.assertIn("new" + sample, packet)

    def prepare_split(self):
        self.register([PICKER, STRINGS])
        self.base = self.commit()
        self.register([PICKER, STRINGS], ["pause"])
        target = "scripts/acceptance/resuming/"
        self.write(target + "build.sh", "build resume")
        self.write(target + "TEST_MAPPING", self.mapping([PICKER], ["resume"]))
        self.write(target + "SPLIT_FROM", "pausing\n")
        return target

    def test_split_requires_both_suites_then_selects_by_path(self):
        self.prepare_split()
        plan = self.plan()
        self.assertEqual(plan["split"], dict(source="pausing", target="resuming", moved=["resume"]))
        self.assertEqual(gate.expected(plan), {"pausing": ["pause"], "resuming": ["resume"]})
        self.assertEqual(local.review_effort(plan), "high")
        self.assertIn("@split/triggers", local.review_items(plan))
        self.base = plan["head"]
        self.write(STRINGS, "translated")
        self.assertEqual(gate.expected(self.plan()), {"pausing": ["pause"]})
        self.write(PICKER, "changed")
        self.assertEqual(gate.expected(self.plan()), gate.expected(plan))

    def test_split_cannot_drop_cases_paths_or_mix_in_product_or_policy_edits(self):
        target = self.prepare_split()
        for file, value in [
                (target + "SPLIT_FROM", "wrong\n"),
                (target + "TEST_MAPPING", self.mapping([PICKER], ["pause"])),
                (SUITE + "TEST_MAPPING", self.mapping([PICKER], ["pause"])),
                (PICKER, "changed picker"),
                ("scripts/acceptance.py", "different policy")]:
            path = self.root / file
            original = path.read_text() if path.exists() else None
            self.write(file, value)
            with self.subTest(file=file), self.assertRaisesRegex(ValueError, "removes"):
                self.plan()
            if original is None:
                path.unlink()
            else:
                self.write(file, original)
        (self.root / target / "SPLIT_FROM").unlink()
        with self.assertRaisesRegex(ValueError, "removes"):
            self.plan()

    def test_split_needs_a_shared_trigger(self):
        self.write(NEW, "unrelated")
        target = self.prepare_split()
        self.write(target + "TEST_MAPPING", self.mapping([NEW], ["resume"]))
        with self.assertRaisesRegex(ValueError, "removes"):
            self.plan()

    def test_scan_pilot_cannot_transfer_a_case_to_a_general_suite(self):
        self.write(SCAN + "TEST_MAPPING", self.mapping([PICKER], ["add-folder", "pause"]))
        self.base = self.commit()
        self.write(SCAN + "TEST_MAPPING", self.mapping([PICKER], ["add-folder"]))
        self.register([PICKER], ["pause"])
        self.write(SUITE + "SPLIT_FROM", "scan-folders\n")
        with self.assertRaisesRegex(ValueError, "removes"):
            self.plan()

    def test_split_rejects_changes_to_a_third_suite(self):
        other = "scripts/acceptance/other/"
        self.write(other + "TEST_MAPPING", self.mapping([STRINGS], ["label"]))
        self.write(other + "build.sh", "build labels")
        self.prepare_split()
        self.write(other + "build.sh", "changed labels")
        with self.assertRaisesRegex(ValueError, "removes"):
            self.plan()

    def test_split_cannot_target_an_existing_suite(self):
        target = "scripts/acceptance/resuming/"
        self.write(target + "TEST_MAPPING", self.mapping([PICKER], ["existing"]))
        self.write(target + "build.sh", "build resume")
        self.prepare_split()
        self.write(target + "TEST_MAPPING", self.mapping([PICKER], ["existing", "resume"]))
        with self.assertRaisesRegex(ValueError, "removes"):
            self.plan()

    def test_split_requires_independent_trigger_approval_even_after_rejection(self):
        self.prepare_split()
        plan = self.plan()
        verdict = self.root / "verdict.json"
        verdict.write_text(json.dumps(dict(head=plan["head"], approved=False, gaps=["Missing trigger"])))
        with self.assertRaisesRegex(ValueError, "independent trigger"):
            local.validate_override(plan, verdict, "disputed gap")
        review = dict(owner=1, state="success", description=gate.override_stamp(REPO, PR, plan))
        self.assertFalse(gate.review_accepted(review, 1, REPO, PR, plan))
        review["description"] = gate.review_stamp(REPO, PR, plan)
        self.assertTrue(gate.review_accepted(review, 1, REPO, PR, plan))

    def test_no_loss_of_existing_paths_or_observations(self):
        for paths, cases in (([NEW], ["add-folder"]), ([PICKER], ["pause"])):
            self.write(SCAN + "TEST_MAPPING", self.mapping(paths, cases))
            with self.assertRaisesRegex(ValueError, "removes"):
                self.plan()

    def test_unchanged_mapping_reads_are_local_to_one_plan_and_repository(self):
        self.write(PICKER, "changed picker")
        head = gate.Tree(self.root, self.commit())
        base = gate.Tree(self.root, self.base)
        oid = base.blobs[SCAN + "TEST_MAPPING"]
        with patch.object(head, "git", wraps=head.git) as reads:
            plan = gate.plan(base, head, [PICKER])
            self.assertEqual(plan["suites"], {"scan-folders": ["add-folder"]})
            self.assertNotIn(("cat-file", "blob", oid), [c.args for c in reads.call_args_list])

        # Neither a new comparison nor a separate checkout may borrow a
        # previous successful read when its own object is unavailable.
        missing = subprocess.CalledProcessError(128, ["git", "cat-file", "blob", oid])
        with patch.object(base, "git", side_effect=missing), self.assertRaises(subprocess.CalledProcessError):
            gate.plan(base, head, [PICKER])
        with tempfile.TemporaryDirectory() as other:
            self.git("clone", "-q", "--no-checkout", "--local", ".", other)
            candidate = gate.Tree(other, head.sha)
            with patch.object(candidate, "git", side_effect=missing), self.assertRaises(subprocess.CalledProcessError):
                gate.plan(base, candidate, [PICKER])

    def test_reused_mapping_still_requires_the_driver_in_the_candidate(self):
        self.write(NEW, "pause")
        self.register()
        self.base = self.commit()
        (self.root / SUITE / "build.sh").unlink()
        with self.assertRaisesRegex(ValueError, r"Missing scripts/acceptance/pausing/build\.sh"):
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

    def test_supervised_run_uses_the_commit_and_stops_on_incomplete_observations(self):
        self.register()
        self.write(NEW, "committed")
        self.write(SUITE + "build.sh", 'cat ' + NEW + ' > "$1/Acceptance"')
        p = self.plan()
        self.write(NEW, "worktree")
        self.git("rm", "--cached", NEW)
        cases = ["pause", "resume"]

        def observe(folder, vm, work):
            self.assertEqual(vm, "guest")
            self.assertEqual((folder / "Acceptance").read_text(), "committed")
            return dict(artifact="f" * 64, mac=cases, vm=received)

        with patch.object(local, "GIT", ["git", "-C", self.root]), \
                patch.dict(os.environ, DUO_TEAM_ID="fixture"), \
                patch.object(local, "output", return_value="0"), \
                patch.object(local, "run_pair", side_effect=observe), patch("builtins.print"):
            received = ["resume"]
            with self.assertRaisesRegex(ValueError, "vm pausing: pause"):
                local.exercise(p, "guest", 21)
            received = cases
            record = local.exercise(p, "guest", 22)
            self.assertEqual(record["attempt"], 22)
            self.assertEqual(record["head"], p["head"])
            self.assertEqual(record["results"]["pausing"]["vm"], cases)

    def test_virtual_host_cannot_start_a_run(self):
        with patch.object(local, "output", return_value="1"), \
                patch.object(local, "run_pair") as pair, patch.object(subprocess, "run") as build, \
                self.assertRaisesRegex(ValueError, "physical Mac"):
            local.exercise(dict(suites={"pausing": ["pause"]}), "guest", 1)
        build.assert_not_called()
        pair.assert_not_called()

    def test_timed_out_build_and_local_probe_stop_the_foreground_child(self):
        # An inherited writer is observable even after the script's shell exits.
        # Closing only the shell on timeout leaves its child holding the FIFO.
        script = """/bin/bash -c 'echo running; exec sleep 6' > "$WRITER"
echo completed
"""
        self.register()
        self.write(NEW, "pause")
        self.write(SUITE + "build.sh", script)
        p = self.plan()
        for stage in ("build", "probe"):
            fifo = self.root / stage
            os.mkfifo(fifo)
            with self.subTest(stage=stage), patch.dict(os.environ, DUO_TEAM_ID="fixture", WRITER=str(fifo)), \
                    os.fdopen(os.open(fifo, os.O_RDONLY | os.O_NONBLOCK), "rb", buffering=0) as reader:
                with self.assertRaises(subprocess.TimeoutExpired):
                    if stage == "build":
                        with patch.object(local, "BUILD_TIMEOUT", 1), patch.object(local, "output", return_value="0"), \
                                patch.object(local, "GIT", ["git", "-C", self.root]), patch("builtins.print"), \
                                patch.object(local, "run_pair", side_effect=AssertionError("unexpected transfer")):
                            local.exercise(p, "vm", 1)
                    else:
                        local.output("/bin/bash", "-c", script, cwd=self.root, timeout=1)
                self.assertEqual(reader.read(8), b"running\n")
                self.assertTrue(select.select([reader], [], [], 2)[0], "child still holds writer")
                self.assertEqual(reader.read(1), b"")

    def test_build_failure_after_writing_an_artifact_cannot_certify_it(self):
        self.register()
        self.write(NEW, "pause")
        output = self.root / "location"
        self.write(SUITE + "build.sh", 'echo ok > "$1/Acceptance"\necho "$1" > "$LOCATION"\nexit 42\n')
        p = self.plan()
        record = self.root / "result"
        prior = dict(id=1, state="pending", context=gate.context(PR, "run"))
        with patch.object(local, "GIT", ["git", "-C", self.root]), \
                patch.dict(os.environ, DUO_TEAM_ID="fixture", LOCATION=str(output)), \
                patch.object(local, "output", return_value="0"), patch.object(local, "run_pair") as pair, \
                patch.object(local, "publish", return_value=1) as publish, patch("builtins.print"), \
                patch.object(gate, "statuses", return_value=[prior]), \
                self.assertRaises(subprocess.CalledProcessError) as error, local.reserve(record) as write:
            local.attempt(PR, p, "run", None, lambda i: write(gate.json_text(local.exercise(p, "guest", i))))
        self.assertEqual(error.exception.returncode, 42)
        pair.assert_not_called()
        self.assertFalse(record.exists())
        self.assertFalse(Path(output.read_text().strip()).parent.exists())
        self.assertEqual([call.args[3] for call in publish.call_args_list], ["pending", "failure"])

    def test_missing_signing_team_stops_before_build(self):
        with patch.object(local, "output", return_value="0"), patch.dict(os.environ, DUO_TEAM_ID=""), \
                patch.object(local, "run_pair") as pair, patch.object(subprocess, "run") as build, \
                self.assertRaisesRegex(ValueError, "DUO_TEAM_ID"):
            local.exercise(dict(suites={"pausing": ["pause"]}), "guest", 1)
        build.assert_not_called()
        pair.assert_not_called()

    def test_export_attributes_cannot_change_the_tested_sources(self):
        self.register()
        self.write(NEW, "let revision = \"$Format:%H$\"")
        self.write(SUITE + "build.sh", "exit 92")
        for name, modifier in [(NEW, "export-subst"), (SUITE + "build.sh", "export-ignore")]:
            self.write(".gitattributes", name + " " + modifier + "\n")
            p = self.plan()
            self.git("update-index", "--assume-unchanged", name)
            with self.subTest(name=name), patch.object(local, "GIT", ["git", "-C", self.root]), \
                    patch.dict(os.environ, DUO_TEAM_ID="fixture"), patch.object(local, "output", return_value="0"), \
                    patch.object(local, "run_pair") as pair, patch("builtins.print"), \
                    self.assertRaisesRegex(ValueError, "export"):
                local.exercise(p, "guest", 1)
            pair.assert_not_called()
            self.git("update-index", "--no-assume-unchanged", name)

    def test_shared_xcode_driver_change_runs_all_consumers(self):
        self.register([STRINGS])
        consumers = {p.parent.name for p in Path(__file__).with_name("acceptance").glob("*/build.sh")
                     if "source scripts/acceptance-xcode.sh" in p.read_text()}
        self.assertIn("brew-guidance", consumers)
        for suite in consumers:
            self.write(f"scripts/acceptance/{suite}/build.sh", "build")
            self.write(f"scripts/acceptance/{suite}/TEST_MAPPING", self.mapping([STRINGS], [suite]))
        self.base = self.commit()
        self.write("scripts/acceptance-xcode.sh", "new cache configuration")
        self.assertEqual(self.plan()["suites"], {suite: [suite] for suite in consumers})

        self.base = self.git("rev-parse", "HEAD")
        self.write("scripts/acceptance/manual-guidance/Probe.swift", "new observation")
        plan = self.plan()
        packet = local.packet("probe", plan, gate.Tree(self.root, self.base), gate.Tree(self.root, "HEAD"))
        self.assertIn("new cache configuration", packet)

    def test_shared_xcode_driver_must_be_a_regular_file(self):
        (self.root / "scripts/acceptance-xcode.sh").symlink_to("elsewhere.sh")
        with self.assertRaisesRegex(ValueError, "regular files"):
            self.plan()

    def test_multiple_suites_owning_a_shared_path_all_run(self):
        self.register([STRINGS])
        other = "scripts/acceptance/copy/"
        self.write(other + "build.sh", "build")
        self.write(other + "TEST_MAPPING", self.mapping([STRINGS], ["wording"]))
        self.base = self.commit()
        self.write(STRINGS, "updated")
        self.assertEqual(self.plan()["suites"], {"pausing": ["pause", "resume"], "copy": ["wording"]})

    def test_shared_case_ids_still_require_separate_executions_and_results(self):
        self.register([STRINGS], ["empty", "refresh"])
        # Both suites produce the same intermediate and product filenames.
        # Neither can start with outputs inherited from the previous build.
        for suite in ("pausing", "copy"):
            self.write(f"scripts/acceptance/{suite}/build.sh", f"""set -eu
test -z "$(ls -A "$1")"
test "$(cat {STRINGS})" = 'shared language file'
mkdir Generated
echo {suite} > Generated/name
cp Generated/name "$1/Acceptance"
""")
        self.write("scripts/acceptance/copy/TEST_MAPPING", self.mapping([STRINGS], ["empty", "single"]))
        self.base = self.commit()
        self.write(STRINGS, "shared language file")
        p = self.plan()
        seen = []

        scratch = self.root / "scratch-volume"
        scratch.mkdir(mode=0o700)
        def observe(products, vm, work):
            self.assertEqual(work.parent, scratch)
            suite = (products / "Acceptance").read_text().strip()
            seen.append(suite)
            cases = ["empty", "refresh"] if suite == "pausing" else ["empty", "single"]
            return dict(artifact=hashlib.sha256(suite.encode()).hexdigest(), mac=cases, vm=cases)

        with patch.object(local, "GIT", ["git", "-C", self.root]), \
                patch.dict(os.environ, DUO_TEAM_ID="fixture"), patch.object(local, "output", return_value="0"), \
                patch.object(local, "run_pair", side_effect=observe), patch("builtins.print"):
            with patch.dict(os.environ, DUO_ACCEPTANCE_BUILD_ROOT=str(scratch)):
                record = local.exercise(p, "vm", 2)
        self.assertEqual(list(scratch.iterdir()), [])
        self.assertEqual(sorted(seen), ["copy", "pausing"])
        review = dict(context=gate.context(PR, "review"), state="success", owner=1, id=1,
                      description=gate.review_stamp(REPO, PR, p))
        pending = dict(context=gate.context(PR, "run"), state="pending", owner=1, id=2)
        success = dict(pending, state="success", id=3, description=gate.acceptance_stamp(REPO, PR, p, record))

        def check():
            body = DATED + gate.PREFIX + gate.json_text(record) + " -->"
            return gate.verify(p, REPO, PR, 1, [success, pending, review], body)

        self.assertIn("4 scenarios each", check())
        results = record["results"]
        correct = results.pop("pausing")
        with self.assertRaisesRegex(ValueError, "exactly these suites"):
            check()
        results["pausing"] = results["copy"]
        with self.assertRaisesRegex(ValueError, "unknown scenario"):
            check()
        results["pausing"] = dict(correct, vm=["empty"])
        with self.assertRaisesRegex(ValueError, "vm pausing: refresh"):
            check()

    def test_no_product_or_gate_change(self):
        self.write("verify/baseline.json", "{}")
        self.assertIsNone(self.plan())
        self.write("docs/new.md", "manual")
        self.assertIsNone(self.plan())

    def test_new_goal_invalidates_review_but_appending_evidence_does_not(self):
        data = {"title": "Pause folders", "head": {"sha": "a"}, "base": {"ref": "main", "sha": "b"},
                "body": "## Intent\r\nKeep the original path.\r\n\r\n## Checks\r\n"}
        reviewed = gate.revision(data)
        self.assertEqual(gate.revision(dict(data, body=data["body"] + "Complete")), reviewed)
        self.assertNotEqual(gate.revision(dict(data, body="## Intent\nRemove the folder.")), reviewed)
        self.assertNotEqual(gate.revision(dict(data, title="Remove folders")), reviewed)
        self.assertNotEqual(gate.revision(dict(data, base=dict(data["base"], ref="release"))), reviewed)

    def test_only_markdown_line_endings_can_introduce_a_heading(self):
        data = dict(title="Folder", head={"sha": "b"}, base={"sha": "a", "ref": "main"})
        goal = "## Intent\nKeep folders."
        for separator in ("\u2028", "\u2029", "\x85", "\v", "\f", "\x1e"):
            body = goal + separator + "# Example\nRestore selection."
            with self.subTest(separator=separator):
                self.assertNotEqual(gate.revision(dict(data, body=body)),
                                    gate.revision(dict(data, body=body.replace("Restore", "Clear"))))
                self.assertTrue(gate.intent(dict(data, body=body)).endswith("Restore selection."))
        for newline in ("\n", "\r", "\r\n"):
            body = (goal + "\n# Example\nUnrelated").replace("\n", newline)
            self.assertEqual(gate.revision(dict(data, body=body)), gate.revision(dict(data, body=goal)))

    def test_multiline_goal_survives_pasting_records_and_editor_line_endings(self):
        data = dict(title="Folder", body="## Intent\nPause discovery.\nKeep the path.")
        original = gate.intent(data)
        for append in ("\n### Verification\nAll results", "\n" + gate.PREFIX + "{} -->",
                       "\n<!-- duo-scan-folders-v2 example -->", "\n## Checks\nResult"):
            with self.subTest(append=append):
                self.assertEqual(gate.intent(dict(data, body=(data["body"] + append).replace("\n", "\r\n"))), original)
        self.assertNotEqual(gate.intent(dict(data, body=data["body"] + "\nAlso resume.")), original)
        for prefix in (gate.PREFIX, scan.PREFIX, "<!-- duo-scan-folders-note "):
            text = prefix + "{} --> Remove the folder. <!-- end -->"
            self.assertIn("Remove the folder.", gate.intent(dict(data, body=data["body"] + "\n" + text)))

    def test_intent_includes_text_after_headings_in_code_examples(self):
        for start, end in [("```sh", "```"), ("~~~~", "~~~~~"), ("````", "````")]:
            body = ("## Intent\nPreserve state\n" + start + "\n# Example\n## Intent\nrun\n" +
                    end + "\nAlso restore selection.\n## Validation\nUnchecked")
            goal = gate.intent(dict(title="State", body=body))
            self.assertIn("# Example", goal)
            self.assertTrue(goal.endswith("Also restore selection."))
            self.assertNotEqual(goal, gate.intent(dict(title="State", body=body.replace("restore", "clear"))))
        with self.assertRaisesRegex(ValueError, "Intent"):
            gate.intent(dict(title="Folder", body="```\n## Intent\nNot a goal\n```"))

    def test_shorter_or_annotated_fences_cannot_end_an_example(self):
        record = gate.PREFIX + "{} -->"
        for opening, inside in [("````", "```"), ("~~~~", "~~~"), ("```", "```text"),
                                ("```", "    ```"), ("~~~", "\t~~~"),
                                ("~~~", "~~~ text"), ("```", "~~~")]:
            sample = f"{opening}shell\n{inside}\n## Intent\n{record}\n{opening}  \n"
            goal = gate.intent(dict(title="Goal", body="## Intent\nCode\n" + sample + "Preserve me."))
            self.assertTrue(goal.endswith("Preserve me."))
            self.assertIn(record, goal)
            sections = gate.prose()["record_sections"]
            self.assertEqual(sections(DATED + sample, required_line=record), [])
            self.assertTrue(sections(DATED + sample + record, required_line=record))

    def test_indented_fence_content_cannot_hide_an_intent_edit(self):
        body = "## Intent\nPreserve paths.\n```text\n    ```\n## Example\n   ```\nRestore selection."
        data = dict(title="Folder", body=body, base=dict(sha="a", ref="main"), head=dict(sha="b"))
        self.assertTrue(gate.intent(data).endswith("Restore selection."))
        self.assertNotEqual(gate.revision(data), gate.revision(dict(data, body=body.replace("Restore", "Clear"))))
        for inline in ("```example`", "    ```", "\t~~~"):
            with self.assertRaisesRegex(ValueError, "Intent"):
                gate.intent(dict(data, body="## Intent\nGoal\n" + inline + "\n## Intent\nDuplicate"))

    def test_equivalent_intent_headings_cannot_introduce_an_unreviewed_goal(self):
        for heading in ("## Intent ##", "##\tIntent", "   ##  Intent #  ", "##   Intent", "## Intent\t##"):
            with self.subTest(heading=heading):
                extra = heading + "\nAlso restore selection."
                self.assertEqual(gate.intent(dict(title="Goal", body=extra)),
                                 gate.intent(dict(title="Goal", body="## Intent\nAlso restore selection.")))
                with self.assertRaisesRegex(ValueError, "Intent"):
                    gate.intent(dict(title="Goal", body="## Intent\nKeep path.\n## Checks\nPassed\n" + extra))
        for text in ("## Intent#", "    ## Intent", "##\u00a0Intent"):
            with self.assertRaisesRegex(ValueError, "Intent"):
                gate.intent(dict(title="Invalid", body=text + "\nKeep path."))

    def test_coverage_requires_an_outcome_when_a_review_is_needed(self):
        data = {"title": "Pause folders", "head": {"sha": "a"}, "base": {"ref": "main", "sha": "b"}}
        for body in ("", "## Intent\n\n## Checks\nunrelated", "## Intent\nA\n## Intent\nB",
                     "## Intent\nA\n## Intent"):
            with self.subTest(body=body), self.assertRaisesRegex(ValueError, "Intent"):
                gate.intent(dict(data, body=body))

    def test_file_enumeration_must_use_one_comparison(self):
        data = {"title": "Pause folders", "head": {"sha": "a"}, "base": {"ref": "main", "sha": "b"},
                "state": "open", "changed_files": 1, "body": "## Intent\nPause."}
        row = json.dumps({"filename": PICKER})
        for changed in [dict(base={"ref": "main", "sha": "c"}), dict(base={"ref": "release", "sha": "b"}),
                        dict(head={"sha": "b"}), dict(state="closed"),
                        dict(body="## Intent\nRemove.")]:
            updates = [json.dumps(data), row, json.dumps(dict(data, **changed))]
            with self.subTest(changed=changed), patch.object(gate, "gh", side_effect=updates), \
                    self.assertRaisesRegex(ValueError, "Comparison"):
                gate.request(REPO, PR, "a")
        docs = dict(data, body="")
        with patch.object(gate, "gh", side_effect=[json.dumps(docs), row, json.dumps(docs)]):
            self.assertEqual(gate.request(REPO, PR, "a"), (docs, [PICKER]))

    def test_closed_or_mismatched_pr_never_starts_file_enumeration(self):
        for state, head in [("closed", self.base), ("open", "c" * 40)]:
            data = json.dumps(dict(state=state, head=dict(sha=head)))
            with patch.object(gate, "gh", return_value=data) as api, self.assertRaisesRegex(ValueError, "PR closed"):
                gate.request(REPO, PR, self.base)
            api.assert_called_once()

    def test_actual_files_projection_carries_a_rename_out_of_the_product(self):
        self.write(NEW, "pause")
        self.base = self.commit()
        self.git("mv", NEW, "Guide.md")
        base = gate.Tree(self.root, self.base)
        renamed = gate.Tree(self.root, self.commit())
        self.register()
        registered = gate.Tree(self.root, self.commit())
        change = dict(filename="Guide.md", previous_filename=NEW, status="renamed")

        def api(*args):
            if "--paginate" not in args:
                return json.dumps(dict(title="Move", head=dict(sha=renamed.sha), base=dict(ref="main", sha=base.sha),
                                       body="## Intent\nRemove pause.", state="open", changed_files=1))
            return subprocess.check_output(["jq", "-r", args[args.index("--jq") + 1]],
                                           input=json.dumps([change]), text=True)

        with patch.object(gate, "gh", side_effect=api):
            _, files = gate.request(REPO, PR, renamed.sha)
        self.assertEqual(files, sorted([NEW, "Guide.md"]))
        with self.assertRaisesRegex(ValueError, "No TEST_MAPPING"):
            gate.plan(base, renamed, files)
        self.assertEqual(gate.plan(base, registered, files)["suites"], {"pausing": ["pause", "resume"]})
        for missing in (None, ""):
            change["previous_filename"] = missing
            with patch.object(gate, "gh", side_effect=api), self.assertRaisesRegex(ValueError, "rename"):
                gate.request(REPO, PR, renamed.sha)

    def test_new_pilot_path_and_case_are_checked_by_the_signed_protocol(self):
        pilot_file = self.root / SCAN / "TEST_MAPPING"
        candidate = json.loads(scan.MAPPING.read_text())
        pilot_file.write_text(json.dumps(candidate))
        self.base = self.commit()
        candidate["paths"].append(NEW)
        candidate["presubmit"].append("pause-folder")
        pilot_file.write_text(json.dumps(candidate))
        self.write(NEW, "pause")
        head = self.commit()
        scope = gate.plan(gate.Tree(self.root, self.base), gate.Tree(self.root, head), [NEW, SCAN + "TEST_MAPPING"])
        self.assertEqual(scope["added"], ["scan-folders/pause-folder"])
        self.assertIn("pause-folder", scope["suites"]["scan-folders"])
        status = dict(context=gate.context(PR, "review"), state="success", owner=1, id=4,
                      description=gate.review_stamp(REPO, PR, scope))
        self.assertIn("Scope reviewed", gate.verify(scope, REPO, PR, 1, [status], DATED))
        signer = pilot.ScanFoldersTests()
        signer.setUpClass()
        signed = signer.lane("mac", sha=head) + signer.lane("vm", sha=head)
        statuses = "\n".join(map(json.dumps, signer.statuses()))
        for omitted in ("mac", "vm", None):
            body = signed + "".join(signer.receipt(lane, "pause-folder", sha=head)
                                    for lane in ("mac", "vm") if lane != omitted)
            data = dict(head=dict(sha=head), base={"repo": {"owner": {"id": 1}}}, changed_files=1, body=body)
            with patch.object(scan, "gh", side_effect=[json.dumps(data), json.dumps([NEW, None]), head, statuses]):
                passed, reason = scan.check(REPO, PR, head, pilot_file)
            self.assertEqual(passed, omitted is None, reason)
            if omitted:
                self.assertIn(omitted + ": pause-folder", reason)

    def test_picker_change_includes_unchanged_mac_and_vm_assertions_in_review(self):
        self.write(SCAN + "TEST_MAPPING", scan.MAPPING.read_text())
        drivers = {}
        for file in ("Interface.swift", "main.swift", "refresh.sh", "run.py", "vm.py"):
            drivers[SCAN + file] = scan.MAPPING.with_name(file).read_text()
            self.write(SCAN + file, drivers[SCAN + file])
        self.base = self.commit()
        self.write(PICKER, "changed picker")
        p = self.plan()
        self.assertEqual(p["added"], [])
        self.assertEqual(p["suites"], {"scan-folders": sorted(scan.plan()[1])})
        packet = local.packet("Update the picker", p, gate.Tree(self.root, self.base), gate.Tree(self.root, p["head"]))
        for path, source in drivers.items():
            self.assertTrue(source and source in packet, path)

    def test_review_requires_each_pilot_observation_alongside_policy_and_product_cases(self):
        self.write(SCAN + "TEST_MAPPING", scan.MAPPING.read_text())
        self.base = self.commit()
        pilot_cases = ["scan-folders/" + case for case in scan.plan()[1]]
        policy = ["@policy/" + item for item in ("selection", "allow", "block", "freshness", "cleanup")]
        for index, extra in enumerate([[], policy, policy + ["pausing/pause", "pausing/resume", "@release/pausing"]]):
            if index == 0:
                self.write(PICKER, "new picker")
            else:
                self.write("scripts/check_scan_folders.py", "pilot verifier " + str(index))
            if index == 2:
                self.write(NEW, "pause")
                self.register()
            plan = self.plan()
            self.base = plan["head"]
            expected = pilot_cases + extra
            self.assertCountEqual(local.review_items(plan), expected)
            rows = [dict(case=k, observation="Observed " + k) for k in expected]
            verdict = dict(approved=True, analysis="Checked all cases", head=plan["head"], gaps=[], notes=[], coverage=rows)
            local.assess(plan, verdict)
            for i, name in enumerate(expected):
                with self.subTest(extra=extra, omitted=name), self.assertRaisesRegex(ValueError, "account"):
                    local.assess(plan, dict(verdict, coverage=rows[:i] + rows[i+1:]))

    def test_renaming_the_picker_to_docs_requires_both_signed_lanes(self):
        self.write(SCAN + "TEST_MAPPING", scan.MAPPING.read_text())
        self.base = self.commit()
        self.git("mv", PICKER, "Guide.md")
        head = self.commit()
        row = dict(filename="Guide.md", previous_filename=PICKER)
        scope = gate.plan(gate.Tree(self.root, self.base), gate.Tree(self.root, head), gate.paths([row], 1))
        self.assertEqual(set(scope["suites"]), {"scan-folders"})
        signer = pilot.ScanFoldersTests()
        signer.setUpClass()
        signed = {lane: signer.lane(lane, sha=head) for lane in ("mac", "vm")}
        status = dict(context=gate.context(PR, "review"), state="success", owner=1,
                      description=gate.review_stamp(REPO, PR, scope))

        def api(*args):
            if "--paginate" in args:
                values = [row] if args[1].endswith("/files") else signer.statuses()
                return subprocess.check_output(["jq", "-r", args[args.index("--jq") + 1]],
                                               input=json.dumps(values), text=True)
            return head if "--jq" in args else json.dumps(data)

        for omitted in ("mac", "vm", None):
            body = "".join(receipts for lane, receipts in signed.items() if lane != omitted)
            data = dict(head=dict(sha=head), base={"repo": {"owner": {"id": 1}}}, changed_files=1, body=body)
            self.assertIn("Scope reviewed", gate.verify(scope, REPO, PR, 1, [status], DATED + body))
            with patch.object(scan, "gh", side_effect=api):
                passed, reason = scan.check(REPO, PR, head)
            self.assertEqual(passed, omitted is None, reason)
            if omitted:
                self.assertIn(omitted + ":", reason)

    def test_pilot_policy_changes_alone_require_every_signed_receipt(self):
        self.write(SCAN + "TEST_MAPPING", scan.MAPPING.read_text())
        self.base = self.commit()
        signed = pilot.ScanFoldersTests()
        signed.setUpClass()
        for file in sorted(scan.GATE_PATHS):
            self.write(file, "policy update")
            p = self.plan()
            head = p["head"]
            self.assertEqual(p["suites"], {"scan-folders": sorted(scan.plan()[1])})
            receipts = {lane: signed.lane(lane, sha=head) for lane in scan.LANES}
            statuses = "\n".join(map(json.dumps, signed.statuses()))
            for omit in [*scan.LANES, None]:
                body = "".join(lines for lane, lines in receipts.items() if lane != omit)
                data = dict(head=dict(sha=head), base={"repo": {"owner": {"id": 1}}}, changed_files=1, body=body)
                with patch.object(scan, "gh", side_effect=[json.dumps(data), json.dumps([file, None]), head, statuses]):
                    passed, reason = scan.check(REPO, PR, head)
                self.assertEqual(passed, omit is None, (file, reason))
                if omit:
                    self.assertIn(omit + ":", reason)
            self.base = head

    def test_stale_base_checkout_cannot_review_a_retargeted_pr(self):
        self.write(PICKER, "pause")
        head = self.commit()
        data = {"title": "Pause", "body": "## Intent\nPause.", "state": "open",
                "head": {"sha": head}, "base": {"ref": "main", "sha": head}, "changed_files": 1}
        replies = [json.dumps(data), json.dumps({"filename": PICKER}), json.dumps(data)]
        with patch.dict(gate.os.environ, GITHUB_REPOSITORY=REPO), \
                patch("sys.argv", ["check", "--pr", str(PR), "--head", head, "--base", self.base]), \
                patch.object(gate, "Tree", side_effect=[gate.Tree(self.root, self.base), gate.Tree(self.root, head)]), \
                patch.object(gate, "gh", side_effect=replies), self.assertRaisesRegex(ValueError, "Base changed"):
            gate.main()

    def test_actions_entry_uses_the_base_after_bootstrap(self):
        # Execute the workflow's shell and real verifier on two committed trees.
        # Only the read-only API responses are local stand-ins.
        workflow = Path(__file__).resolve().parents[1] / ".github/workflows/acceptance-coverage.yml"
        source = workflow.read_text()
        # Updating the goal or adding the run record does not push a commit.
        # Check the actual subscription before simulating those deliveries.
        events = re.search(r"^on:\n  pull_request:\n    types: \[([^\]\n]+)\]$", source, re.MULTILINE)
        self.assertIsNotNone(events)
        self.assertCountEqual([event.strip() for event in events[1].split(",")],
                              ["opened", "reopened", "synchronize", "edited", "ready_for_review"])
        step = textwrap.dedent(source.split("        run: |\n", 1)[1])
        script = "scripts/check_acceptance_coverage.py"
        prose = "scripts/check_real_machine_record.py"
        self.assertEqual(source.count(prose), 2)
        self.write(prose, Path(gate.__file__).with_name("check_real_machine_record.py").read_text())
        self.base = self.commit()
        self.write(script, Path(gate.__file__).read_text())
        bootstrap = self.commit()
        self.write(script, "raise SystemExit('Do not execute the proposed verifier')")
        proposed = self.commit()
        self.git("checkout", "--detach", "-q", bootstrap)
        self.write(PICKER, "updated picker")
        product = self.commit()
        with tempfile.TemporaryDirectory() as tmp:
            work = Path(tmp)
            (work / "python3").symlink_to(sys.executable)
            api = work / "gh"
            api.write_text("#!/bin/sh\ncase \"$*\" in\n*/files*) printf '%s' \"$ROW\";;\n"
                           "*/statuses*) printf '%s' \"$STATUS\";;\n*) printf '%s' \"$DATA\";;\nesac\n")
            api.chmod(0o700)
            for folder in ("baseline", "candidate"):
                self.git("worktree", "add", "-q", "--detach", str(work / folder), self.base)
            for base, head in [(self.base, bootstrap), (bootstrap, proposed), (bootstrap, product)]:
                for folder, commit in [("baseline", base), ("candidate", head)]:
                    self.git("-C", str(work / folder), "checkout", "-q", "--detach", commit)
                data = dict(title="Policy", state="open", changed_files=1, body="## Intent\nReview the protocol.",
                            head={"sha": head}, base={"ref": "main", "sha": base, "repo": {"owner": {"id": 1}}})
                path = PICKER if head == product else script
                plan = gate.plan(gate.Tree(self.root, base), gate.Tree(self.root, head), [path])
                plan.update(gate.revision(data))
                status = dict(context=gate.context(PR, "review"), state="success", owner=1, id=1,
                              description=gate.review_stamp(REPO, PR, plan))
                env = dict(os.environ, PATH=tmp + os.pathsep + os.environ["PATH"], GITHUB_REPOSITORY=REPO,
                           PR=str(PR), BASE=base, HEAD_SHA=head, DATA=json.dumps(data),
                           ROW=json.dumps(dict(filename=path)), STATUS=json.dumps(status))

                def run(**overrides):
                    return subprocess.run(["/bin/bash", "-ec", step], cwd=work, env=dict(env, **overrides),
                                          text=True, capture_output=True)

                if head == product:
                    self.assertIn("dated real-machine result", run().stdout)
                    data["body"] += "\n" + DATED
                    env["DATA"] = json.dumps(data)
                result = run()
                self.assertEqual(result.returncode, 0, result.stderr + result.stdout)
                self.assertIn("PASS Scope reviewed", result.stdout)
                # Retargeting can keep both checkout SHAs identical. The live
                # target name must still invalidate the previous approval.
                for change in (dict(title="Other goal"), dict(body=data["body"].replace("Review", "Replace")),
                               dict(base=dict(data["base"], ref="release"))):
                    edited = run(DATA=json.dumps(dict(data, **change)))
                    self.assertNotEqual(edited.returncode, 0)
                    self.assertIn("Missing current independent acceptance review", edited.stdout)
                for inputs in (dict(HEAD_SHA=base), dict(BASE=head), dict(STATUS="")):
                    rejected = run(**inputs)
                    self.assertNotEqual(rejected.returncode, 0)
                    self.assertIn("FAIL", rejected.stdout)

            # Use the workflow's sparse lists, with no parser in the candidate
            # checkout. The version and notes must be read from git objects.
            self.write("scripts/self_changelog.py", Path(gate.__file__).with_name("self_changelog.py").read_text())
            self.release_fixture()
            base, head = self.base, self.commit()
            changed = self.git("diff", "--name-only", base, head).splitlines()
            patterns = re.findall(r"sparse-checkout: \|\n((?:            [^\n]+\n)+)", source)
            self.assertEqual(len(patterns), 2)
            for folder, commit, listing in zip(("baseline", "candidate"), (base, head), patterns):
                checkout = str(work / folder)
                self.git("-C", checkout, "checkout", "-q", "--detach", commit)
                self.git("-C", checkout, "sparse-checkout", "set", "--no-cone", *listing.split())
            self.assertFalse((work / "candidate/App/project.yml").exists())
            data.update(changed_files=len(changed), head={"sha": head}, body="")
            data["base"]["sha"] = base
            env.update(BASE=base, HEAD_SHA=head, DATA=json.dumps(data), STATUS="",
                       ROW="\n".join(json.dumps(dict(filename=path)) for path in changed))
            result = run()
            self.assertEqual(result.returncode, 0, result.stderr + result.stdout)
            self.assertIn("Validated release versions", result.stderr)
            (work / "baseline/scripts/self_changelog.py").unlink()
            self.assertNotEqual(run().returncode, 0)

    def test_introducing_pr_can_generate_review_without_tools_on_its_base(self):
        files = ["scripts/" + name for name in ("acceptance.py", "check_acceptance_coverage.py",
                 "test_check_acceptance_coverage.py", "test_acceptance_runner.py")]
        for name in files:
            self.write(name, (Path(__file__).resolve().parents[1] / name).read_text())
        head = self.commit()
        data = dict(title="Introduce policy", body="## Intent\nCheck new files.", state="open",
                    changed_files=len(files), head={"sha": head}, base={"ref": "main", "sha": self.base, "repo": {"owner": {"id": 1}}})
        history = []
        native = subprocess.run

        def api(*args):
            if args[0] == "user":
                return "1"
            if "--paginate" in args:
                rows = [dict(filename=file) for file in files] if args[1].endswith("/files") else history
                return subprocess.check_output(["jq", "-r", args[args.index("--jq") + 1]], input=json.dumps(rows), text=True)
            if "/statuses/" in args[0]:
                fields = dict(args[i+1].split("=", 1) for i, a in enumerate(args) if a == "-f")
                history.insert(0, dict(fields, id=len(history)+1, creator={"id": 1}))
                return str(history[0]["id"])
            return json.dumps(data)

        def execute(command, **kwargs):
            if command[0] != "codex":
                return native(command, **kwargs)
            self.assertIn("+def require_protocol(", kwargs["input"])
            self.assertIn("Check new files.", kwargs["input"])
            result = command[command.index("--output-last-message") + 1]
            result.write_text(json.dumps(dict(head=head, approved=approved, analysis="Reviewed protocol.",
                                              gaps=[] if approved else ["[P1] missing path"], notes=[],
                                              causes=[] if approved else [dict(key="path", kind="proof")],
                                              coverage=[dict(case="@policy/" + name, observation="checked " + name)
                                                        for name in ("selection", "allow", "block", "freshness", "cleanup")])))

        with tempfile.TemporaryDirectory() as temp, patch.object(local, "ROOT", self.root), \
                patch.object(local, "GIT", ["git", "-C", self.root]), patch.object(gate, "gh", side_effect=api), \
                patch.object(subprocess, "run", side_effect=execute), patch("builtins.print"):
            args = ["acceptance", "plan", "--pr", str(PR), "--packet", str(Path(temp) / "input")]
            with patch("sys.argv", args):
                local.main()
                self.assertFalse(history)
                args[1] = "review"
                approved = False
                with self.assertRaisesRegex(ValueError, "did not approve"):
                    local.main()
                self.assertEqual(history[0]["state"], "failure")
                approved = True
                args[1] = "plan"
                args[-1] = str(Path(temp) / "follow-up")
                local.main()
                self.assertIn("Follow-up round 2", Path(args[-1]).read_text())
                args[1] = "review"
                local.main()
            scope = gate.plan(gate.Tree(self.root, self.base), gate.Tree(self.root, head), files)
            scope.update(gate.revision(data))
            self.assertIn("Scope reviewed", gate.verify(scope, local.REPO, PR, 1, gate.statuses(local.REPO, head), ""))

    def policy_packets(self):
        # Both candidates pass their own checks. Only one exercises the
        # changed refusal and would fail against the original policy.
        policy = "scripts/check_real_machine_record.py"
        fixture = "scripts/test_check_real_machine_record.py"
        old = "def accepts(records):\n    return len(records) >= 1\n"
        new = old.replace(">= 1", "== 1")
        controls = textwrap.dedent("""
            from check_real_machine_record import accepts
            assert not accepts([])
            assert accepts(["verified"])
        """)
        multiple = 'assert not accepts(["verified", "verified"])\nassert not accepts(["A", "B", "C"])\n'
        goal = ("Given a list of already verified machine records, accept exactly one. "
                "Preserve rejection of empty lists. Reject multiple records, including duplicates.")
        self.write(policy, old)
        self.write(fixture, controls)
        self.base = self.commit()
        for complete in (False, True):
            self.write(fixture, controls + (multiple if complete else ""))
            self.write(policy, old)
            cmd = [sys.executable, "-B", fixture]
            before = subprocess.run(cmd, cwd=self.root, capture_output=True, text=True)
            self.assertEqual(before.returncode, int(complete), before.stderr)
            if complete:
                self.assertIn("AssertionError", before.stderr)
            self.write(policy, new)
            p = self.plan()
            subprocess.run(cmd, cwd=self.root, check=True)
            self.assertEqual(p["suites"], {})
            self.assertIn(policy, p["policy"])
            packet = local.packet(goal, p, gate.Tree(self.root, self.base), gate.Tree(self.root, p["head"]))
            self.assertIn(controls, packet)
            self.assertEqual(multiple in packet, complete)
            yield complete, p, packet

    def test_policy_review_sees_the_difference_between_controls_and_changed_refusal(self):
        self.assertEqual(len(list(self.policy_packets())), 2)

    def live_policy_review(self):
        """Opt in to a real review of each synthetic policy-only diff."""
        for complete, plan, packet in self.policy_packets():
            with tempfile.TemporaryDirectory() as tmp:
                verdict = Path(tmp) / "decision.json"
                if complete:
                    local.review(plan, packet, verdict)
                else:
                    with self.assertRaisesRegex(ValueError, "did not approve"):
                        local.review(plan, packet, verdict)
                    rejected = json.loads(verdict.read_text())
                    self.assertIs(rejected["approved"], False)
                    self.assertRegex(" ".join(rejected["gaps"]).lower(), "duplicat|multiple|two|more than one")

    def test_policy_review_receives_the_workflow_around_the_diff_and_its_callers(self):
        workflows = {
            "acceptance-coverage": "acceptance_coverage",
            "real-machine": "real_machine_record",
            "adversarial-review": "adversarial_review",
        }
        for workflow in workflows:
            self.write(".github/workflows/" + workflow + ".yml", "trigger for " + workflow + "\n" + "# context\n" * 8)
        self.base = self.commit()
        for workflow, check in workflows.items():
            path = ".github/workflows/" + workflow + ".yml"
            for target in (path, "scripts/check_" + check + ".py"):
                with (self.root / target).open("a") as f:
                    f.write("execute " + check)
                p = self.plan()
                packet = local.packet("review selection", p, gate.Tree(self.root, self.base), gate.Tree(self.root, p["head"]))
                with self.subTest(target=target):
                    self.assertIn((self.root / path).read_text(), packet)
                self.base = p["head"]

    def test_workflow_review_reads_both_scan_and_prose_decisions(self):
        checks = ["scripts/" + prefix + name + ".py" for name in ("scan_folders", "real_machine_record")
                  for prefix in ("check_", "test_check_")]
        for path in checks:
            self.write(path, "implementation of " + path)
        self.base = self.commit()
        self.write(".github/workflows/real-machine.yml", "execute checks")
        p = self.plan()
        packet = local.packet("test both", p, gate.Tree(self.root, self.base), gate.Tree(self.root, "HEAD"))
        for path in checks:
            self.assertIn("implementation of " + path, packet)

    def test_shared_parser_review_includes_the_existing_intent_and_receipt_fixtures(self):
        for name in ("real_machine_record", "acceptance_coverage"):
            self.write("scripts/check_" + name + ".py", name + " implementation")
            self.write("scripts/test_check_" + name + ".py", name + " acceptance checks")
        self.base = self.commit()
        self.write("scripts/check_real_machine_record.py", "new receipt placement behavior")
        p = self.plan()
        packet = local.packet("test both", p, gate.Tree(self.root, self.base), gate.Tree(self.root, "HEAD"))
        for text in ("acceptance_coverage implementation", "acceptance_coverage acceptance checks",
                     "real_machine_record acceptance checks", "new receipt placement behavior"):
            self.assertIn(text, packet)

    def test_review_of_signature_policy_sees_unchanged_checks(self):
        path = "scripts/verify-signature.sh"
        self.write(path, "prepare\n" + "work\n" * 18 + "check signing team")
        self.base = self.commit()
        self.write(path, "new preparation\n" + "work\n" * 18 + "check signing team")
        p = self.plan()
        packet = local.packet("verify", p, gate.Tree(self.root, self.base), gate.Tree(self.root, "HEAD"))
        self.assertIn("check signing team", packet)

    def test_gates_and_review_policy_require_review(self):
        files = [".github/workflows/" + name + ".yml" for name in
                 ("acceptance-coverage", "real-machine", "adversarial-review")]
        files += ["scripts/" + prefix + name + ".py" for name in
                  ("acceptance_coverage", "real_machine_record", "adversarial_review", "scan_folders")
                  for prefix in ("check_", "test_check_")]
        for file in files + ["scripts/self_changelog.py", "scripts/verify-signature.sh", "scripts/acceptance.py", "scripts/test_acceptance_runner.py"]:
            self.write(file, "changed")
            with self.subTest(file=file):
                scope = self.plan()
                self.assertIsNotNone(scope)
                self.assertEqual(scope["policy"], [file])
                with self.assertRaisesRegex(ValueError, "review"):
                    gate.verify(scope, REPO, PR, 1, [], "")
            self.base = self.git("rev-parse", "HEAD")

    def test_publishers_and_ci_must_use_the_same_base_protocol(self):
        self.assertIsNone(local.require_protocol(gate.Tree(self.root, self.base)))
        supervisor = self.root / "scripts/acceptance.py"
        verifier = self.root / "scripts/check_acceptance_coverage.py"
        signature = self.root / "scripts/verify-signature.sh"
        prose = self.root / "scripts/check_real_machine_record.py"
        notes = self.root / "scripts/self_changelog.py"
        notes.write_text("baseline release parser")
        prose.write_text("baseline Markdown parser")
        supervisor.write_text("baseline runner")
        verifier.write_text("baseline validator")
        signature.write_text("baseline signing requirements")
        baseline = gate.Tree(self.root, self.commit())
        with patch.object(local, "__file__", str(supervisor)), patch.object(gate, "__file__", str(verifier)):
            local.require_protocol(baseline)
            for source in (supervisor, verifier, signature, prose, notes):
                saved = source.read_bytes()
                source.write_text("candidate uses a new status format")
                with self.subTest(name=source.name), self.assertRaisesRegex(ValueError, "base"):
                    local.require_protocol(baseline)
                source.write_bytes(saved)

    def test_a_policy_only_review_includes_the_unchanged_checks(self):
        self.write("scripts/check_acceptance_coverage.py", "current verifier")
        self.write("scripts/test_check_acceptance_coverage.py", "failure and success cases")
        self.write("scripts/test_acceptance_runner.py", "runner cases")
        self.base = self.commit()
        self.write("scripts/acceptance.py", "new supervisor behavior")
        p = self.plan()
        packet = local.packet("policy", p, gate.Tree(self.root, self.base), gate.Tree(self.root, "HEAD"))
        self.assertIn("failure and success cases", packet)
        self.assertIn("runner cases", packet)
        self.assertIn("current verifier", packet)
        self.assertEqual(gate.expected(p), {})
        with self.assertRaisesRegex(ValueError, "review"):
            gate.verify(p, REPO, PR, 1, [], "")
        status = dict(context=gate.context(PR, "review"), owner=1, state="success", id=4,
                      description=gate.review_stamp(REPO, PR, p))
        self.assertIn("Scope reviewed", gate.verify(p, REPO, PR, 1, [status], ""))

    def test_renamed_policy_fixture_still_shows_removed_and_proposed_assertions(self):
        script = "scripts/test_acceptance_runner.py"
        self.write(script, "assert observed == expected")
        self.write("scripts/check_acceptance_coverage.py", "current verifier")
        self.write("scripts/test_check_acceptance_coverage.py", "current checks")
        self.write("scripts/acceptance.py", "current supervisor")
        self.base = self.commit()
        self.git("mv", script, "scripts/test_moved.py")
        scope = self.plan()
        self.assertEqual(scope["policy"], [script])
        packet = local.packet("move tests", scope, gate.Tree(self.root, self.base), gate.Tree(self.root, "HEAD"))
        self.assertIn("-assert observed == expected", packet)
        self.assertIn("+assert observed == expected", packet)
        self.assertIn("scripts/test_moved.py", packet)

    def test_members_of_a_suite_cannot_disappear(self):
        self.register()
        self.base = self.commit()
        self.git("rm", "-qr", SUITE)
        with self.assertRaisesRegex(ValueError, "removes"):
            self.plan()

    def test_renames_and_incomplete_input(self):
        entry = {"filename": "docs/example.md", "previous_filename": PICKER}
        self.assertEqual(set(gate.paths([entry], 1)), {PICKER, "docs/example.md"})
        for changes, count in [([], 1), ([entry], 2), ([{"filename": "docs/example.md"}] * 2, 2),
                               ([{"filename": str(i)} for i in range(3000)], 3000)]:
            with self.assertRaisesRegex(ValueError, "file list"):
                gate.paths(changes, count)


class Records(unittest.TestCase):
    def setUp(self):
        self.plan = dict(base="0" * 40, intent=gate.digest("Title"), head="a" * 40, suites={"pausing": ["pause", "resume"]}, added=[], files=[NEW], policy=[])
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
                           DATED + line if body is None else body)

    def test_signed_in_owner_confirms_full_result(self):
        self.assertIn("2 scenarios each", self.check())

    def test_a_correct_record_still_requires_a_dated_result_for_product_changes(self):
        line = gate.PREFIX + gate.json_text(self.evidence) + " -->"
        for path in [STRINGS, "App/project.yml"]:
            self.plan["files"] = [path]
            self.review["description"] = gate.review_stamp(REPO, PR, self.plan)
            self.end["description"] = gate.acceptance_stamp(REPO, PR, self.plan, self.evidence)
            for intro in ["", "Real-machine: not needed — release\n", "## Real-machine result\n- Passed\n",
                          DATED + "## Unrelated\n", DATED + "## Real-machine result\n- Unrelated\n",
                          DATED + "~~~\n",
                          "## Real-machine result (2026-02-30)\n- Passed\n", "## Real-machine result (2026-02-28)\n"]:
                with self.subTest(path=path, intro=intro), self.assertRaisesRegex(ValueError, "dated"):
                    self.check(body=intro + line)
            self.assertIn("2 scenarios each", self.check())
            self.assertIn("2 scenarios each", self.check(body=DATED + "### Details\n" + line))

    def test_unicode_separators_do_not_turn_prose_into_machine_evidence(self):
        line = gate.PREFIX + gate.json_text(self.evidence) + " -->"
        for separator in ("\u2028", "\u2029", "\x85", "\v", "\f"):
            with self.subTest(separator=separator), self.assertRaises(ValueError):
                self.check(body=DATED + "Example" + separator + line)

    def test_only_real_fence_delimiters_are_excluded_from_result_text(self):
        line = gate.PREFIX + gate.json_text(self.evidence) + " -->"
        for sample in ("```duo check``` passed on 2026-12-19\n- Checked\n",
                       "~~~~\n```duo check``` passed on 2026-12-19\n~~~~\n",
                       "````\n```duo check passed on 2026-12-19\n````\n"):
            with self.subTest(sample=sample):
                self.assertIn("2 scenarios each", self.check(body="## Real-machine result\n" + sample + line))
        with self.assertRaisesRegex(ValueError, "dated"):
            self.check(body="## Real-machine result\n```run-2026-12-19\nsuccess\n```\n" + line)

    def test_scenario_identifier_cannot_supply_the_written_date(self):
        case = "migration-2026-12-19"
        self.plan["suites"]["pausing"].append(case)
        self.result.update(mac=["pause", "resume", case], vm=["pause", "resume", case])
        self.review["description"] = gate.review_stamp(REPO, PR, self.plan)
        self.end["description"] = gate.acceptance_stamp(REPO, PR, self.plan, self.evidence)
        line = gate.PREFIX + gate.json_text(self.evidence) + " -->"
        with self.assertRaisesRegex(ValueError, "dated"):
            self.check(body="## Real-machine result\n- Passed\n" + line)
        for marker in (line, line.replace(gate.PREFIX, scan.PREFIX)):
            for text in (marker, "```html\n" + marker + "\n```"):
                sections = gate.prose()["record_sections"]("## Real-machine result\n" + text)
                self.assertEqual(sections[0][1:3], (False, 0))
        example = "```html\n" + line.replace(gate.PREFIX, scan.PREFIX) + "\n```\n"
        with self.assertRaisesRegex(ValueError, "dated"):
            self.check(body="## Real-machine result\n- Passed\n" + example + line)
        self.assertIn("3 scenarios each", self.check(body=DATED + example + line))
        self.assertIn("3 scenarios each", self.check(body=DATED + line))

    def test_mixed_change_still_needs_both_protocols(self):
        _, cases = scan.plan()
        self.plan["suites"]["scan-folders"] = sorted(cases)
        self.review["description"] = gate.review_stamp(REPO, PR, self.plan)
        self.end["description"] = gate.acceptance_stamp(REPO, PR, self.plan, self.evidence)
        self.assertIn("2 scenarios each", self.check())
        body = gate.PREFIX + gate.json_text(self.evidence) + " -->"
        data = dict(body=body, changed_files=2, head={"sha": self.plan["head"]},
                    base={"repo": {"owner": {"id": 1}}})
        files = "\n".join(json.dumps([name, None]) for name in [PICKER, NEW])
        with patch.object(scan, "gh", side_effect=[json.dumps(data), files, self.plan["head"], ""]):
            self.assertEqual(scan.check(REPO, PR, self.plan["head"]), (False, scan.MISSING))
        signed = pilot.ScanFoldersTests()
        signed.setUpClass()
        both = DATED + body + "\n" + signed.lane("mac", sha=self.plan["head"]) + signed.lane("vm", sha=self.plan["head"])
        data["body"] = both
        statuses = "\n".join(map(json.dumps, signed.statuses()))
        with patch.object(scan, "gh", side_effect=[json.dumps(data), files, self.plan["head"], statuses]):
            passed, reason = scan.check(REPO, PR, self.plan["head"])
            self.assertTrue(passed, reason)
        self.assertIn("2 scenarios each", self.check(body=both))
        self.result["vm"] = ["pause"]
        with self.assertRaisesRegex(ValueError, "vm pausing: resume"):
            self.check()

    def test_no_old_or_partial_scope_review(self):
        for wrong in (dict(owner=2), dict(state="failure"), dict(state="pending"),
                      dict(description=gate.review_stamp(REPO, 7, self.plan)),
                      dict(description=gate.review_stamp(REPO, PR, dict(self.plan, head="c" * 40))),
                      dict(description=gate.review_stamp(REPO, PR, dict(self.plan, added=["pausing/pause"])))):
            with self.subTest(wrong=wrong), self.assertRaisesRegex(ValueError, "review"):
                self.check([dict(self.review, **wrong), *self.records])

    def test_intent_edits_alone_invalidate_a_policy_review(self):
        pr = dict(title="Original", body="## Intent\nPreserve visibility.")
        p = dict(self.plan, files=[], suites={}, intent=gate.digest(gate.intent(pr)))
        record = dict(self.review, description=gate.review_stamp(REPO, PR, p))
        self.assertIn("Scope reviewed", gate.verify(p, REPO, PR, 1, [record], ""))
        for change in [dict(title="New goal"), dict(body="## Intent\nHide the folder.")]:
            updated = dict(p, intent=gate.digest(gate.intent(dict(pr, **change))))
            with self.assertRaisesRegex(ValueError, "review"):
                gate.verify(updated, REPO, PR, 1, [record], "")

    def test_same_head_statuses_on_another_pr_cannot_grant_or_revoke_approval(self):
        other = PR + 1
        unrelated_review = dict(self.review, context=gate.context(other, "review"), id=23,
                                description=gate.review_stamp(REPO, other, self.plan))
        unrelated_run = dict(self.start, context=gate.context(other, "run"), id=24)
        body = DATED + gate.PREFIX + gate.json_text(self.evidence) + " -->"
        for state in ("pending", "failure"):
            history = [dict(unrelated_run, state=state), unrelated_review, *self.records]
            self.assertIn("2 scenarios each", self.check(history))
            with self.assertRaisesRegex(ValueError, "Unconfirmed"):
                gate.verify(self.plan, REPO, other, 1, history, body)
            history.insert(0, dict(unrelated_review, state=state, id=25))
            self.assertIn("2 scenarios each", self.check(history))
            with self.assertRaisesRegex(ValueError, "review"):
                gate.verify(self.plan, REPO, other, 1, history, body)

    def test_newer_status_blocks_older_success_regardless_of_case(self):
        for item in [self.review, self.end]:
            for state in ["pending", "failure"]:
                newer = dict(item, id=33, context=item["context"].upper(), state=state)
                with self.assertRaisesRegex(ValueError, "review|Unconfirmed"):
                    self.check([newer, *self.records])
        self.assertIn("2 scenarios each", self.check([dict(item, context=item["context"].upper())
                                                     for item in self.records]))

    def test_fresh_review_cannot_reuse_a_run_from_a_different_comparison(self):
        self.plan["target"] = "main"
        self.review["description"] = gate.review_stamp(REPO, PR, self.plan)
        self.end["description"] = gate.acceptance_stamp(REPO, PR, self.plan, self.evidence)
        self.assertIn("2 scenarios each", self.check())
        for field in ("base", "target", "intent"):
            plan = dict(self.plan, **{field: "d" * len(self.plan[field])})
            reviewed = dict(self.review, description=gate.review_stamp(REPO, PR, plan))
            body = DATED + gate.PREFIX + gate.json_text(self.evidence) + " -->"
            with self.assertRaisesRegex(ValueError, "review"):
                gate.verify(plan, REPO, PR, 1, self.records, body)
            with self.assertRaisesRegex(ValueError, "Unconfirmed"):
                gate.verify(plan, REPO, PR, 1, [self.end, self.start, reviewed], body)

    def test_malformed_evidence_is_rejected_independently_of_the_stamp(self):
        for value in (None, [], {}, dict(self.evidence, extra=True)):
            with self.assertRaisesRegex(ValueError, "evidence"):
                gate.validate(self.plan, value)
        for values in ("pause", None, [None]):
            self.result["vm"] = values
            with self.assertRaisesRegex(ValueError, "observations"):
                gate.validate(self.plan, self.evidence)
        self.result["vm"] = self.result["mac"]
        for attempt in (None, -1, 0, True, "2", 2.5):
            with self.assertRaisesRegex(ValueError, "attempt"):
                gate.validate(self.plan, dict(self.evidence, attempt=attempt))
        for value in (None, 123, "", "b" * 63, "x" * 64, "b" * 65):
            self.result["artifact"] = value
            with self.assertRaisesRegex(ValueError, "artifact"):
                gate.validate(self.plan, self.evidence)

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
        for wrong in [dict(id=12), dict(owner=2), dict(state="failure")]:
            with self.subTest(wrong=wrong), self.assertRaisesRegex(ValueError, "Unconfirmed"):
                self.check([self.end, dict(self.start, **wrong), self.review])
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
                self.check(body=DATED + body)


class Supervisor(unittest.TestCase):
    def setUp(self):
        self.data = dict(state="open", title="Title", body="## Intent\nPause.", head={"sha": "a" * 40},
                         base={"ref": "main", "sha": "0" * 40})
        self.plan = dict(**gate.revision(self.data), suites={"pausing": ["pause", "resume"]},
                         added=["pausing/pause"], files=[NEW], policy=[])
        self.verdict = dict(head=self.plan["head"], approved=True, analysis="behaviors covered", gaps=[], notes=[],
                            coverage=[dict(case="pausing/" + name, observation="checked " + name)
                                      for name in ("pause", "resume")])
        self.verdict["coverage"].append(dict(case="@release/pausing", observation="swiftc -O in build.sh"))

    def test_fresh_verdict_must_explain_every_case(self):
        local.assess(self.plan, self.verdict)
        # Non-blocking notes do not fail approval.
        local.assess(self.plan, dict(self.verdict, notes=["Consider also checking empty input"]))
        rows = self.verdict["coverage"]
        for changes in [dict(head="c" * 40), dict(approved=False), dict(analysis=""),
                        dict(gaps=["missing button test"]), dict(notes="not a list"), dict(notes=[123]),
                        dict(coverage=[]),
                        dict(coverage=rows[:-1]), dict(coverage=rows[:1] * len(rows)),
                        dict(coverage=[rows[0], dict(rows[1], observation="  "), rows[2]]),
                        dict(coverage=[*rows[:-1], dict(rows[-1], observation=" ")]),
                        dict(coverage=[*rows, dict(case="unknown", observation="extra")])]:
            with self.subTest(changes=changes), self.assertRaises(ValueError):
                local.assess(self.plan, dict(self.verdict, **changes))

    def test_policy_review_must_account_for_approval_refusal_and_compatibility(self):
        p = dict(self.plan, policy=["scripts/acceptance.py"], suites={}, files=[])
        verdict = dict(self.verdict, coverage=[])
        with self.assertRaisesRegex(ValueError, "account"):
            local.assess(p, verdict)
        for name in ("selection", "allow", "block", "freshness", "cleanup"):
            verdict["coverage"].append(dict(case="@policy/" + name, observation="Verified " + name))
        local.assess(p, verdict)
        for index in range(len(verdict["coverage"])):
            rows = verdict["coverage"]
            with self.assertRaisesRegex(ValueError, "account"):
                local.assess(p, dict(verdict, coverage=rows[:index] + rows[index+1:]))

    def test_only_complete_output_lines_are_observations(self):
        for sep in ("\u2028", "\u2029", "\x85", "\v", "\f"):
            with self.subTest(sep=sep):
                self.assertEqual(local.observations("log" + sep + "CASE pause\nCASE resume\n"), ["resume"])
                with self.assertRaisesRegex(ValueError, "Malformed"):
                    local.observations("CASE pause" + sep + "CASE resume")
        self.assertEqual(local.observations("CASE pause\r\nCASE resume\n"), ["pause", "resume"])

    def test_a_process_exit_or_a_count_is_not_evidence(self):
        cases = local.observations("PASS\n2 OK\nCASE pause\nCASE pause\n")
        self.assertEqual(cases, ["pause", "pause"])
        for lane in gate.LANES:
            for reported in (cases, [], ["resume"]):
                run = dict(artifact="0" * 64, mac=["pause", "resume"], vm=["pause", "resume"])
                run[lane] = reported
                with self.subTest(lane=lane, reported=reported), self.assertRaises(ValueError):
                    gate.validate(self.plan, dict(head=self.plan["head"], attempt=1, results={"pausing": run}))

    def test_changed_base_or_interrupted_driver_never_reaches_success(self):
        for interrupt in (True, False):
            with patch.object(local, "publish", return_value=7) as publish, \
                    patch.object(gate, "statuses", return_value=[dict(context=gate.context(PR, "run"), id=7, state="pending")]), \
                    patch.object(gate, "gh", return_value=json.dumps(dict(self.data, base={"ref": "main", "sha": "1" * 40}))), \
                    self.assertRaises((KeyboardInterrupt, ValueError)):
                def perform(number):
                    if interrupt:
                        raise KeyboardInterrupt
                    return "complete"
                local.attempt(PR, self.plan, "run", None, perform)
            self.assertEqual([call.args[3] for call in publish.call_args_list], ["pending", "failure"])

    def test_cannot_silently_retry_over_a_success_or_an_active_attempt(self):
        for state in ("success", "pending"):
            with patch.object(local, "publish") as publish, self.assertRaises(ValueError):
                local.attempt(PR, self.plan, "run", dict(state=state), lambda _: self.fail("should not run"))
            publish.assert_not_called()

    def test_failed_probe_can_be_retried_without_replacing_a_record(self):
        data = dict(self.data, base={**self.data["base"], "repo": {"owner": {"id": 1}}})
        review = dict(context=gate.context(PR, "review"), owner=1, state="success",
                      description=gate.review_stamp(local.REPO, PR, self.plan))
        active = dict(context=gate.context(PR, "run"), state="pending", id=8)
        failed = dict(active, state="failure", id=7)
        record = dict(attempt=8, head=self.plan["head"], results={
            "pausing": dict(mac=["pause", "resume"], vm=["pause", "resume"], artifact="1" * 64)})
        with tempfile.TemporaryDirectory() as temp:
            path = Path(temp) / "record"
            command = ["acceptance", "run", "--pr", str(PR), "--vm", "guest", "--record", str(path)]
            with patch("sys.argv", command), patch("builtins.print"), patch.object(local, "require_protocol"), \
                    patch.object(gate, "Tree", return_value=unittest.mock.Mock(sha=self.plan["head"])), \
                    patch.object(gate, "request", return_value=(data, [NEW])), \
                    patch.object(gate, "plan", return_value=dict(self.plan)), \
                    patch.object(gate, "gh", side_effect=["1", "1", json.dumps(data), "1"]), \
                    patch.object(local, "output", return_value=""), \
                    patch.object(gate, "statuses", side_effect=[[review], [active, review], [failed, review],
                                                               [active, failed, review], [review]]), \
                    patch.object(local, "publish", return_value=8) as publish, \
                    patch.object(local, "exercise", side_effect=[ValueError("VM failed"), record]) as exercise:
                with self.assertRaisesRegex(ValueError, "VM failed"):
                    local.main()
                self.assertFalse(path.exists())
                local.main()
                with self.assertRaises(FileExistsError):
                    local.main()
                self.assertEqual(exercise.call_count, 2)
                self.assertEqual(path.read_text(), gate.PREFIX + gate.json_text(record) + " -->\n")
                self.assertEqual([c.args[3] for c in publish.call_args_list],
                                 ["pending", "failure", "pending", "success"])

    def test_changed_snapshot_does_not_certify_an_attempt(self):
        for newer in ("pending", "success"):
            for fails in (False, True):
                current = dict(context=gate.context(PR, "run"), id=8, state=newer)
                with patch.object(local, "publish", return_value=7) as publish, \
                        patch.object(gate, "gh", return_value=json.dumps(self.data)), \
                        patch.object(gate, "statuses", return_value=[current]), \
                        self.assertRaisesRegex(ValueError, "probe failed" if fails else "active attempt"):
                    def finish(number):
                        if fails:
                            raise ValueError("probe failed")
                        return "complete"
                    local.attempt(PR, self.plan, "run", None, finish)
                self.assertEqual([call.args[3] for call in publish.call_args_list], ["pending"])

    def test_review_effort_tiers_by_risk(self):
        base = dict(self.plan, policy=[], suites={"ui": ["row"]}, files=["App/Sources/RemoteLinuxWorkbench.swift"])
        self.assertEqual(local.review_effort(base), "medium")
        self.assertEqual(local.review_effort(dict(base, files=["App/Sources/DesignView.swift"])), "medium")
        self.assertEqual(local.review_effort(base, "high"), "high")
        self.assertEqual(local.review_effort(dict(base, policy=["scripts/acceptance.py"])), "high")
        self.assertEqual(local.review_effort(dict(base, suites={"scan-folders": ["add-folder"]})), "high")
        for high_file in (
            "App/Helper/HelperService.swift",
            "App/Shared/OwnTeamIdentifier.swift",
            "App/Sources/Signing/Verifier.swift",
            "App/project.yml",
            "CLI/Package.swift",
            "DuoUpdaterCore/Package.resolved",
            "DuoUpdaterCore/Package@swift-6.2.swift",
            "LinuxCLI/Cargo.toml",
            "DuoUpdaterCore/Sources/DuoUpdaterCore/Install/VendorInstaller.swift",
            "DuoUpdaterCore/Sources/DuoUpdaterCore/Engine/UpdatePolicy.swift",
            "App/Sources/PrivilegedHelperClient.swift",
            "App/Sources/BrewSudoPasswordPanel.swift",
        ):
            with self.subTest(file=high_file):
                self.assertEqual(local.review_effort(dict(base, files=[high_file])), "high")
        self.assertEqual(local.review_effort(dict(base, policy=["scripts/acceptance.py"]), "medium"), "medium")
        with self.assertRaisesRegex(ValueError, "Unsupported review effort"):
            local.review_effort(base, "low")

    def test_owner_override_stamp_respects_owner_plan_and_machine_evidence(self):
        expected_override = "Owner-approved " + gate.digest([REPO, PR, self.plan])
        self.assertEqual(gate.override_stamp(REPO, PR, self.plan), expected_override)
        self.assertNotEqual(expected_override, gate.review_stamp(REPO, PR, self.plan))
        override = dict(context=gate.context(PR, "review"), id=10, state="success", owner=1,
                        description=expected_override)
        run_start = dict(context=gate.context(PR, "run"), id=20, state="pending", owner=1)
        evidence = dict(head=self.plan["head"], attempt=20,
                        results={"pausing": {"artifact": "b" * 64, "mac": ["pause", "resume"], "vm": ["pause", "resume"]}})
        run_end = dict(run_start, id=21, state="success",
                       description=gate.acceptance_stamp(REPO, PR, self.plan, evidence))
        line = gate.PREFIX + gate.json_text(evidence) + " -->"
        # Valid owner override + Mac/VM run passes.
        self.assertIn("2 scenarios each", gate.verify(self.plan, REPO, PR, 1, [run_end, run_start, override], DATED + line))
        # Owner override cannot skip Mac/VM evidence on product suites.
        with self.assertRaisesRegex(ValueError, "Expected one Mac and VM acceptance record"):
            gate.verify(self.plan, REPO, PR, 1, [override], DATED)
        # Non-owner override is rejected.
        with self.assertRaisesRegex(ValueError, "review"):
            gate.verify(self.plan, REPO, PR, 1, [run_end, run_start, dict(override, owner=2)], DATED + line)
        # Reusing an owner override after intent, target, base or head changes is rejected.
        for field, value in (("intent", "e" * 64), ("target", "release"), ("base", "1" * 40), ("head", "c" * 40)):
            with self.subTest(changed=field), self.assertRaisesRegex(ValueError, "review"):
                gate.verify(dict(self.plan, **{field: value}), REPO, PR, 1, [run_end, run_start, override], DATED + line)
        # Policy-only PR passes with owner override.
        policy_plan = dict(self.plan, files=[], suites={}, policy=["scripts/acceptance.py"])
        policy_override = dict(override, description=gate.override_stamp(REPO, PR, policy_plan))
        self.assertIn("Scope reviewed", gate.verify(policy_plan, REPO, PR, 1, [policy_override], ""))


class FollowUpReviewRounds(unittest.TestCase):
    def setUp(self):
        d = tempfile.TemporaryDirectory()
        self.addCleanup(d.cleanup)
        self.root = Path(d.name)
        state = patch.object(local, "REVIEW_STATE", self.root / ".git/reviews")
        state.start()
        self.addCleanup(state.stop)
        self.git("init", "-q")
        self.write("App/Sources/Demo.swift", "v1\n")
        self.write("scripts/acceptance/demo/TEST_MAPPING", json.dumps({"paths": ["App/Sources/Demo.swift"], "presubmit": ["ok"]}))
        self.write("scripts/acceptance/demo/build.sh", "swiftc -O")
        self.base = self.commit()

    def git(self, *args):
        return subprocess.check_output(
            ["git", "-c", "user.name=Fixture", "-c", "user.email=test@example.invalid",
             "-c", "commit.gpgsign=false", "-C", self.root, *args], text=True).strip()

    def write(self, path, text):
        file = self.root / path
        file.parent.mkdir(parents=True, exist_ok=True)
        file.write_text(text, encoding="utf-8")

    def commit(self):
        self.git("add", "-A")
        self.git("commit", "-qm", "fixture")
        return self.git("rev-parse", "HEAD")

    def plan(self):
        head = self.commit()
        changed = self.git("diff", "--name-only", "--no-renames", self.base, head).splitlines()
        return gate.plan(gate.Tree(self.root, self.base), gate.Tree(self.root, head), changed)

    def test_probe_export_and_comparison_exclude_only_ci_tools(self):
        import tarfile
        for path in ("scripts/ci_proxy_queue.py", ".github/workflows/ci.yml", "scripts/test_ci_namespace_proxy.py"):
            self.write(path, "scheduler")
        ci = gate.Tree(self.root, self.commit())
        self.assertTrue(local.same_inputs(ci, self.base))
        archive = self.root / ".git/snapshot.tar"
        self.git("archive", "-o", str(archive), ci.sha, "--", *local.BUILD_PATHS)
        with tarfile.open(archive) as exported:
            self.assertEqual({f.name for f in exported if f.isfile()}, gate.Tree(self.root, self.base).files())
        driver = "scripts/acceptance/demo/build.sh"
        (self.root / driver).chmod(0o755)
        self.git("update-index", "--chmod=+x", driver)
        self.git("commit", "-qm", "Make probe driver executable")
        executable = gate.Tree(self.root, "HEAD")
        self.assertEqual(ci.blobs[driver], executable.blobs[driver])
        self.assertFalse(local.same_inputs(executable, ci.sha))
        ci = executable
        for name in ("App/Sources/Other.swift", "scripts/acceptance/demo/build.sh",
                     "scripts/acceptance/demo/ci_fixture.py", "scripts/pinned-xcodegen.sh", ".gitattributes"):
            self.write(name, "changed")
            after = gate.Tree(self.root, self.commit())
            self.assertFalse(local.same_inputs(after, ci.sha), name)
            ci = after

    def test_sixth_repair_needs_a_change_since_latest_rejection(self):
        path = "App/Sources/Demo.swift"
        data = dict(state="open", title="Demo", body="## Intent\nPreserve selection.",
                    base=dict(ref="main", sha=self.base, repo={"owner": {"id": 1}}), head={})
        directory = local.REVIEW_STATE / local.REPO / str(PR)
        directory.mkdir(parents=True)
        history = {}
        for i in range(1, 6):
            self.write(path, f"change {i}")
            head = data["head"]["sha"] = self.commit()
            failed = dict(owner=1, state="failure", context=gate.context(PR, "review"))
            history[head] = [failed, dict(failed, state="pending", id=i)]
            record = dict(gate.revision(data), round=i, attempt=i, approved=False,
                          gaps=["[P1] missing proof"], causes=[dict(key=f"cause-{i}", kind="proof")])
            if i >= 4:
                record["owner_follow_up"] = "Repair"
            local.save_round(directory / f"round-{i}.json", record)
        self.git("commit", "--allow-empty", "-qm", "Same patch")
        data["head"]["sha"] = self.git("rev-parse", "HEAD")
        packet = self.root / ".git/sixth"
        with patch("sys.argv", ["acceptance", "plan", "--pr", str(PR), "--owner-follow-up",
                                "--reason", "Check new repair", "--packet", str(packet)]), \
                patch.object(local, "ROOT", self.root), patch.object(gate, "request", return_value=(data, [path])), \
                patch.object(gate, "statuses", side_effect=lambda _, sha: history[sha]), patch("builtins.print"), \
                patch.object(local, "review") as model, patch.object(local, "publish") as publish:
            with self.assertRaisesRegex(ValueError, "changed PR diff"):
                local.main()
            self.assertFalse(packet.exists())
            self.write(path, "real repair")
            data["head"]["sha"] = self.commit()
            local.main()
            self.assertIn("+real repair", packet.read_text())
            self.assertIn("cause-5", packet.read_text())
            model.assert_not_called()
            publish.assert_not_called()

    def test_sync_approval(self):
        self.sync_comparison(True)

    def test_sync_rejection(self):
        self.sync_comparison(False)

    def test_sync_repair_rejected(self):
        self.sync_comparison(False, "reject")

    def test_sync_repair_superseded(self):
        self.sync_comparison(False, "supersede")

    def test_sync_repair_round_six(self):
        self.sync_comparison(False, start=4)

    def test_sync_repair_round_seven(self):
        self.sync_comparison(False, start=5)

    def test_sync_after_disputed_repair(self):
        self.sync_comparison(False, "reject", 5, "approve")

    def test_disputed_sync_is_terminal(self):
        self.sync_comparison(False, "reject", 3, "reject")

    def test_disputed_sync_rechecks_publication(self):
        self.sync_comparison(False, "reject", 4, "supersede")

    def sync_comparison(self, approve, repair="approve", start=3, dispute=None):
        path = "App/Sources/Demo.swift"
        self.write(path, "v2")
        guide = "docs/demo.md"
        self.write(guide, "approved guide")
        first = self.plan()
        data = dict(state="open", title="Demo", body="## Intent\nCheck demo.",
                    base=dict(ref="main", sha=self.base, repo={"owner": {"id": 1}}),
                    head={"sha": first["head"]})
        first.update(gate.revision(data))
        directory = local.REVIEW_STATE / local.REPO / str(PR)
        directory.mkdir(parents=True)
        source = directory / f"round-{start}.json"
        record = dict(first, round=start, attempt=9, approved=True, gaps=[], causes=[],
                      analysis="Old trigger verified", coverage=[dict(case="demo/ok", observation="Old row")])
        local.save_round(source, record)
        original = source.read_bytes()
        success = dict(context=gate.context(PR, "review"), owner=1, state="success",
                       description=gate.review_stamp(local.REPO, PR, first))
        pending = dict(success, state="pending", id=9)
        prior = [success, pending]
        posted = []
        packet = self.root / ".git/sync"
        self.git("switch", "-q", "--detach", self.base)
        self.write("scripts/acceptance/demo/build.sh", "swiftc -O -whole-module-optimization")
        data["base"]["sha"] = self.commit()
        self.write(guide, "approved guide")
        self.write(path, "v3")
        data["head"]["sha"] = self.commit()

        def post(pr, sha, stage, state, description):
            self.assertEqual((pr, sha, stage), (PR, data["head"]["sha"], "review"))
            posted.insert(0, dict(id=len(posted)+1, owner=1, context=gate.context(PR, stage),
                                  state=state, description=description))
            return posted[0]["id"]

        def command(action, mode="--owner-sync"):
            with patch("sys.argv", ["acceptance", action, "--pr", str(PR), "--packet", str(packet),
                                    *([mode, "--reason", "Check updated assertions"] if mode else [])]), patch("builtins.print"), \
                    patch.object(local, "ROOT", self.root), patch.object(local, "GIT", ["git", "-C", self.root]), \
                    patch.object(gate, "request", return_value=(data, [path, guide])), \
                    patch.object(gate, "statuses", side_effect=lambda _, sha: prior if sha == first["head"] else posted), \
                    patch.object(gate, "gh", side_effect=lambda key, *_: "1" if key == "user" else json.dumps(data)), \
                    patch.object(local, "publish", side_effect=post):
                local.main()

        with self.assertRaisesRegex(ValueError, "changes differ"):
            command("plan")
        self.git("switch", "-q", "--detach", first["head"])
        self.write("other", "not synchronized")
        data["head"]["sha"] = self.commit()
        with self.assertRaisesRegex(ValueError, "advanced target"):
            command("plan")
        self.git("switch", "-q", "--detach", data["base"]["sha"])
        self.write(path, "v2")
        self.write(guide, "different guide")
        data["head"]["sha"] = self.commit()
        with patch.object(local, "review") as reviewer, self.assertRaisesRegex(ValueError, "changes differ"):
            command("plan")
        reviewer.assert_not_called()
        self.assertFalse(posted)
        self.assertFalse((directory / f"round-{start+1}.json").exists())
        self.write(guide, "approved guide")
        data["head"]["sha"] = self.commit()
        for change in (dict(owner=2), dict(state="failure"), dict(id=12)):
            prior[1] = dict(pending, **change)
            with self.assertRaisesRegex(ValueError, "matching independent"):
                command("plan")
        prior[1] = pending
        with patch.object(local, "shared_round", return_value=start+2), self.assertRaisesRegex(ValueError, "prior independent"):
            command("plan")
        source.rename(directory / "round-2.json")
        local.save_round(directory / "round-2.json", dict(record, round=2))
        command("plan")
        self.assertIn("Synchronization review 3", packet.read_text())
        packet.unlink()
        source.write_bytes(original)
        command("plan")
        text = packet.read_text()
        self.assertIn("Old trigger verified", text)
        self.assertIn("Old row", text)
        self.assertIn("Changed base paths", text)
        self.assertIn("Changed head paths", text)
        self.assertIn("swiftc -O -whole-module-optimization", text)
        self.assertIn("+v2", text)
        original_check = local.check_sync_status

        def supersede(*args):
            original_check(*args)
            pending["id"] += 1

        with patch.object(local, "check_sync_status", side_effect=supersede), \
                patch.object(local, "review") as reviewer, self.assertRaisesRegex(ValueError, "matching independent"):
            command("review")
        reviewer.assert_not_called()
        self.assertFalse(posted)
        destination = directory / f"round-{start+1}.json"
        self.assertFalse(destination.exists())
        pending["id"] = 9
        gaps = [] if approve else ["[P1] Missing observation"]
        verdict = dict(head=data["head"]["sha"], approved=approve, analysis="Checked", gaps=gaps, notes=[],
                       causes=[] if approve else [dict(key="observation", kind="proof")],
                       coverage=[dict(case="demo/ok", observation="Visible demo"),
                                 dict(case="@release/demo", observation="swiftc -O")])
        with patch("sys.stdin", None), \
                patch.object(local, "review", return_value=verdict) as reviewer:
            if approve:
                command("review")
                current = dict(first, **gate.revision(data))
                self.assertEqual(posted[0]["description"], gate.review_stamp(local.REPO, PR, current))
            else:
                with self.assertRaisesRegex(ValueError, "did not approve"):
                    command("review")
        reviewer.assert_called_once()
        self.assertEqual(reviewer.call_args.args[1], text)
        self.assertEqual([s["state"] for s in posted], ["success" if approve else "failure", "pending"])
        saved = json.loads(destination.read_bytes())
        self.assertEqual((saved["owner_sync"], saved["approved"], saved["gaps"]), (True, approve, gaps))
        self.assertEqual(source.read_bytes(), original)
        packet.unlink()
        for mode in ("--owner-sync", "--owner-follow-up"):
            with self.assertRaisesRegex(ValueError, "prior independent|has been used|recorded blocker"):
                command("plan", mode)
        self.assertEqual(len(posted), 2)

        mode = "--owner-sync-repair"
        with self.assertRaisesRegex(ValueError, "rejected synchronization"):
            command("plan", mode)
        rejected = data["head"]["sha"]
        prior[:] = posted
        posted.clear()
        first = dict(first, head=rejected)
        self.git("commit", "--allow-empty", "-qm", "same diff")
        data["head"]["sha"] = self.git("rev-parse", "HEAD")
        if approve:
            with self.assertRaisesRegex(ValueError, "rejected synchronization"):
                command("plan", mode)
            self.git("switch", "-q", "--detach", data["base"]["sha"])
            self.write("upstream", "second advance")
            data["base"]["sha"] = self.commit()
            self.git("switch", "-q", "--detach", rejected)
            self.git("merge", "-q", "--no-edit", data["base"]["sha"])
            data["head"]["sha"] = self.git("rev-parse", "HEAD")
            with patch.dict(prior[1], id=999), self.assertRaisesRegex(ValueError, "matching independent"):
                command("plan", None)
            command("plan", None)
            self.assertFalse(posted)
            with patch.object(local, "review", return_value=dict(verdict, head=data["head"]["sha"])) as reviewer:
                command("review", None)
            reviewer.assert_called_once()
            self.assertEqual(posted[0]["description"], gate.review_stamp(local.REPO, PR, dict(first, **gate.revision(data))))
            self.assertTrue(json.loads((directory / f"round-{start+2}.json").read_text())["owner_sync"])
            return
        with self.assertRaisesRegex(ValueError, "changed PR diff"):
            command("plan", mode)
        def refuse(reason):
            with self.assertRaisesRegex(ValueError, reason):
                command("plan", mode)
            self.assertFalse(packet.exists())
            self.assertFalse((directory / f"round-{start+2}.json").exists())
            self.assertFalse(posted)

        self.git("switch", "-q", "--detach", data["base"]["sha"])
        self.write("upstream", "advanced")
        data["base"]["sha"] = self.commit()
        self.write(path, "fixed")
        self.write(guide, "approved guide")
        data["head"]["sha"] = self.commit()
        refuse("must include")
        self.git("switch", "-q", "--detach", rejected)
        self.write(path, "fixed")
        data["head"]["sha"] = self.commit()
        refuse("must include")
        self.git("merge", "-q", "--no-edit", data["base"]["sha"])
        data["head"]["sha"] = self.git("rev-parse", "HEAD")
        for change in (dict(owner_sync=False), dict(gaps=[], causes=[]), dict(target="other"),
                       dict(pending=True), dict(owner_follow_up=" ")):
            local.save_round(destination, dict(saved, **change))
            refuse("Interrupted|rejected synchronization")
        local.save_round(destination, saved)
        data["base"]["ref"] = "other"
        refuse("rejected synchronization")
        local.save_round(destination, dict(saved, target="other"))
        refuse("rejected synchronization")
        local.save_round(destination, saved)
        data["base"]["ref"] = "main"
        with patch.object(local, "shared_round", return_value=start+3), self.assertRaisesRegex(ValueError, "rejected synchronization"):
            command("plan", mode)
        self.assertFalse(posted)
        self.assertFalse(packet.exists())
        data["title"] += " changed"
        with self.assertRaisesRegex(ValueError, "rejected synchronization"):
            command("plan", mode)
        data["title"] = "Demo"
        prior[1]["id"] += 1
        with self.assertRaisesRegex(ValueError, "failed owner"):
            command("plan", mode)
        prior[1]["id"] -= 1
        command("plan", mode)
        text = packet.read_text()
        self.assertIn(gaps[0], text)
        self.assertIn("+fixed", text)
        self.assertFalse(posted)
        before = destination.read_bytes()

        def decide(*args, **kwargs):
            if repair == "supersede":
                prior[0]["state"] = "success"
            return dict(verdict, head=data["head"]["sha"], approved=repair != "reject",
                        gaps=gaps if repair == "reject" else [],
                        causes=[dict(key="repair-path", kind="proof")] if repair == "reject" else [])

        with patch.object(local, "review", side_effect=decide) as reviewer:
            if repair == "approve":
                command("review", mode)
                current = dict(first, **gate.revision(data))
                self.assertEqual(posted[0]["description"], gate.review_stamp(local.REPO, PR, current))
            else:
                error = "failed owner" if repair == "supersede" else "did not approve"
                with self.assertRaisesRegex(ValueError, error):
                    command("review", mode)
        reviewer.assert_called_once()
        self.assertEqual(reviewer.call_args.args[1], text)
        self.assertEqual([s["state"] for s in posted], ["success" if repair == "approve" else "failure", "pending"])
        self.assertEqual(destination.read_bytes(), before)
        result = json.loads((directory / f"round-{start+2}.json").read_bytes())
        self.assertTrue(result["sync_repair"])
        self.assertEqual(result["approved"], repair != "reject")
        packet.unlink()
        if dispute:
            old = directory / f"round-{start+2}.json"
            original_repair = old.read_bytes()
            next_round = directory / f"round-{start+3}.json"

            def override():
                verdict_file = self.root / ".git/rejected.json"
                verdict_file.write_text(json.dumps(dict(verdict, head=data["head"]["sha"])))
                command("approve-override", "--verdict=" + str(verdict_file))

            override()
            first = dict(first, **gate.revision(data))
            stamp = gate.override_stamp(local.REPO, PR, first)
            self.assertEqual([s["state"] for s in posted], ["success", "pending", "failure", "pending"])
            self.assertEqual(posted[0]["description"], stamp)
            self.assertEqual(old.read_bytes(), original_repair)
            prior[:] = posted
            posted.clear()
            self.git("switch", "-q", "--detach", data["base"]["sha"])
            self.write("upstream", "new base")
            data["base"]["sha"] = self.commit()
            self.git("switch", "-q", "--detach", first["head"])
            self.git("merge", "-q", "--no-edit", data["base"]["sha"])
            synced = data["head"]["sha"] = self.git("rev-parse", "HEAD")

            def deny(reason):
                with self.assertRaisesRegex(ValueError, reason):
                    command("plan")
                self.assertFalse(packet.exists())
                self.assertFalse(next_round.exists())
                self.assertFalse(posted)

            self.write(guide, "changed patch")
            data["head"]["sha"] = self.commit()
            deny("changes differ")
            self.git("switch", "-q", "--detach", synced)
            data["head"]["sha"] = synced
            data["title"] += " changed"
            deny("prior independent")
            data["title"] = "Demo"
            data["base"]["ref"] = "other"
            deny("prior independent")
            data["base"]["ref"] = "main"
            for index in range(4):
                for change in [dict(owner=2), dict(state="error")]:
                    saved_status = prior[index]
                    prior[index] = dict(saved_status, **change)
                    deny("matching owner override")
                    prior[index] = saved_status
            prior[3]["id"] += 1
            deny("matching owner override")
            prior[3]["id"] -= 1
            prior[0]["description"] = gate.review_stamp(local.REPO, PR, first)
            deny("matching owner override")
            prior[0]["description"] = stamp
            prior[0]["description"] = gate.override_stamp(local.REPO, PR, dict(first, intent="different"))
            deny("matching owner override")
            prior[0]["description"] = gate.override_stamp(local.REPO, PR, dict(first, split=True))
            real_plan = gate.plan
            with patch.object(gate, "plan") as get_plan:
                def split_source(base, head, files):
                    value = real_plan(base, head, files)
                    if head.sha == first["head"]:
                        value["split"] = True
                    return value
                get_plan.side_effect = split_source
                deny("matching owner override")
            prior[0]["description"] = stamp
            command("plan")
            text = packet.read_text()
            self.assertIn(gaps[0], text)
            self.assertIn("No previous approval applies", text)
            self.assertIn("+fixed", text)
            self.assertIn("swiftc -O -whole-module-optimization", text)
            self.assertFalse(posted)
            prior.insert(0, dict(pending, id=44))
            with patch.object(local, "review") as reviewer, self.assertRaisesRegex(ValueError, "matching owner override"):
                command("review")
            reviewer.assert_not_called()
            self.assertFalse(posted)
            self.assertFalse(next_round.exists())
            prior.pop(0)

            def reassess(*args, **kwargs):
                if dispute == "supersede":
                    prior.insert(0, dict(pending, id=55))
                return dict(verdict, head=synced, approved=dispute != "reject",
                            gaps=gaps if dispute == "reject" else [],
                            causes=[dict(key="dispute-check", kind="proof")] if dispute == "reject" else [])

            with patch.object(local, "review", side_effect=reassess) as reviewer:
                if dispute == "approve":
                    command("review")
                    expected = gate.review_stamp(local.REPO, PR, dict(first, **gate.revision(data)))
                    self.assertEqual(posted[0]["description"], expected)
                else:
                    error = "matching owner override" if dispute == "supersede" else "did not approve"
                    with self.assertRaisesRegex(ValueError, error):
                        command("review")
            reviewer.assert_called_once()
            self.assertEqual(reviewer.call_args.args[1], text)
            self.assertEqual([e["state"] for e in posted], ["success" if dispute == "approve" else "failure", "pending"])
            self.assertEqual(old.read_bytes(), original_repair)
            decision = json.loads(next_round.read_bytes())
            self.assertTrue(decision["override_sync"] and decision["owner_sync"])
            self.assertEqual(decision["approved"], dispute != "reject")
            packet.unlink()
            if dispute == "reject":
                before_status = json.dumps(posted)
                before_history = {p.name: p.read_bytes() for p in directory.glob("round-*.json")}
                with self.assertRaisesRegex(ValueError, "cannot be overridden"):
                    override()
                self.assertEqual(json.dumps(posted), before_status)
                self.assertEqual({p.name: p.read_bytes() for p in directory.glob("round-*.json")}, before_history)
            if dispute == "approve":
                first = dict(first, **gate.revision(data))
                prior[:] = posted
                posted.clear()
                self.git("switch", "-q", "--detach", data["base"]["sha"])
                self.write("upstream", "advance after final decision")
                data["base"]["sha"] = self.commit()
                self.git("switch", "-q", "--detach", first["head"])
                self.git("merge", "-q", "--no-edit", data["base"]["sha"])
                data["head"]["sha"] = self.git("rev-parse", "HEAD")
                with self.assertRaisesRegex(ValueError, "cannot be revalidated"):
                    command("plan", "--revalidate")
                self.assertFalse(packet.exists())
                self.assertFalse(posted)
            self.write(path, "another repair")
            data["head"]["sha"] = self.commit()
            for option in (mode, "--owner-sync", "--owner-follow-up"):
                with self.assertRaisesRegex(ValueError, "rejected synchronization|has been used|prior independent|budget"):
                    command("plan", option)
            self.assertEqual(len(posted), 0 if dispute == "approve" else 2)
            return
        if repair == "approve" and start == 3:
            # Another actual base advance needs its own fresh assessment.
            first = current
            prior[:] = posted
            posted.clear()
            self.git("switch", "-q", "--detach", data["base"]["sha"])
            self.write("upstream", "advanced again")
            data["base"]["sha"] = self.commit()
            self.git("switch", "-q", "--detach", first["head"])
            self.git("merge", "-q", "--no-edit", data["base"]["sha"])
            data["head"]["sha"] = self.git("rev-parse", "HEAD")
            command("plan", None)
            self.assertIn("Synchronization review 6", packet.read_text())
            self.assertFalse((directory / "round-6.json").exists())
            self.assertFalse(posted)
            return
        self.write(path, "another edit")
        data["head"]["sha"] = self.commit()
        if repair == "reject":
            command("plan", None)
            self.assertIn("Focused follow-up round 6", packet.read_text())
            self.assertIn("repair-path", packet.read_text())
            self.assertEqual(len(posted), 2)
            return
        for option in (mode, "--owner-follow-up", "--owner-sync"):
            with self.assertRaisesRegex(ValueError, "rejected synchronization|recorded blocker|prior independent|tracked causes"):
                command("plan", option)
        self.assertEqual(len(posted), 2)

    def test_rebase_reuses_only_matching_material_and_verified_observations(self):
        path = "App/Sources/Demo.swift"
        self.write(path, "v2\n")
        first = self.plan()
        data = dict(state="open", title="Demo", body="## Intent\nCheck demo.",
                    base=dict(ref="main", sha=self.base, repo={"owner": {"id": 1}}),
                    head={"sha": first["head"]})
        first.update(gate.revision(data))
        history = {}

        def post(pr, head, stage, state, desc):
            rows = history.setdefault(head, [])
            number = sum(map(len, history.values())) + 1
            rows.insert(0, dict(context=gate.context(pr, stage), id=number,
                                state=state, owner=1, description=desc))
            return number

        def refresh(key, *_):
            if key == "user":
                return "1"
            if invalidate_source in ("receipt", "competing"):
                reads.append(key)
                if len(reads) == 2:
                    if invalidate_source == "receipt":
                        return json.dumps(dict(data, body=prefix))
                    post(PR, data["head"]["sha"], "run", "pending", "Competing run")
            elif invalidate_source == "review":
                history[data["head"]["sha"]].insert(0, dict(old_status, state="failure"))
            elif invalidate_source == "attempt":
                history[data["head"]["sha"]].append(dict(context=gate.context(PR, "run"), id=0,
                                                         state="failure", owner=1, description="Earlier failure"))
            elif invalidate_source:
                history[first["head"]].insert(0, dict(old_status, state="failure"))
            return json.dumps(data)

        invalidate_source = False

        def command(action, file, *extra, worktree=self.root, publish=post):
            with patch("sys.argv", ["acceptance", action, "--pr", str(PR), "--packet",
                                    str(self.root / ".git" / file), *extra]), patch("builtins.print"), \
                    patch.object(local, "ROOT", worktree), patch.object(local, "GIT", ["git", "-C", worktree]), \
                    patch.object(gate, "request", return_value=(data, [path])), \
                    patch.object(gate, "statuses", side_effect=lambda repo, sha: history.get(sha, [])), \
                    patch.object(gate, "gh", side_effect=refresh), \
                    patch.object(local, "publish", side_effect=publish):
                local.main()

        command("plan", "initial")
        native = subprocess.run

        def reviewer(cmd, **kwargs):
            if cmd[0] != "codex":
                return native(cmd, **kwargs)
            cmd[cmd.index("--output-last-message") + 1].write_text(json.dumps(dict(
                head=data["head"]["sha"], approved=True, analysis="Checked", gaps=[], notes=[],
                coverage=[dict(case="demo/ok", observation="Visible demo"),
                          dict(case="@release/demo", observation="swiftc -O")])))

        with patch.object(subprocess, "run", side_effect=reviewer):
            command("review", "initial")

        def rebase(name, content):
            self.git("switch", "-q", "--detach", first["base"])
            self.write(name, content)
            data["base"]["sha"] = self.commit()
            self.write(path, "v2\n")
            data["head"]["sha"] = self.commit()

        rebase("README.md", "unrelated")
        old_status = history[first["head"]][0]
        for change in [dict(owner=2), dict(state="pending"), dict(state="failure"),
                       dict(description=gate.override_stamp(local.REPO, PR, first))]:
            history[first["head"]].insert(0, dict(old_status, **change))
            with self.assertRaisesRegex(ValueError, "independent approval"):
                command("plan", "check", "--revalidate")
            history[first["head"]].pop(0)
        with self.assertRaisesRegex(ValueError, "insufficient"):
            command("plan", "check", "--revalidate", "--effort", "high")
        data["title"] = "Different goal"
        with self.assertRaisesRegex(ValueError, "independent approval"):
            command("plan", "check", "--revalidate")
        data["title"] = "Demo"
        ledger = local.REVIEW_STATE.parent / "flow/pilot.json"
        ledger.parent.mkdir(exist_ok=True)
        peer = dict(first, kind="code", round=1, result="blocked", causes=[dict(key="demo", kind="proof")])
        events = [peer, dict(first, kind="dispute", round=1, keys=["demo"])]
        ledger.write_text(json.dumps({str(PR): dict(events=events)}))
        with self.assertRaisesRegex(ValueError, "ask the user.*demo"):
            command("plan", "check", "--revalidate")
        self.assertNotIn(data["head"]["sha"], history)
        with local.review_history(PR) as (directory, _):
            self.assertFalse(list(directory.glob("revalidated-*.json")))
        events.append(dict(first, kind="diagnosis", round=1, keys=[], disputes=["demo"], history=local.diagnosis_history(events), note="User clarified"))
        ledger.write_text(json.dumps({str(PR): dict(events=events)}))
        command("plan", "check", "--revalidate")
        check = self.root / ".git/check"
        self.assertIn("README.md", check.read_text())
        with self.assertRaisesRegex(ValueError, "reason"):
            command("review", "check", "--revalidate")
        opts = ("--revalidate", "--reason", "Only the guide changed")
        with self.assertRaisesRegex(ValueError, "exact packet"):
            command("review", "initial", *opts)
        self.assertNotIn(data["head"]["sha"], history)
        with patch.object(local, "review") as model:
            command("review", "check", *opts)
            model.assert_not_called()
        current = dict(first, **gate.revision(data))
        rows = history[current["head"]]
        with local.review_history(PR) as (directory, last):
            record = directory / f"revalidated-{rows[1]['id']}.json"
            self.assertEqual(json.loads(record.read_text()),
                             dict(source=first["head"], plan=current, reason="Only the guide changed"))
            self.assertEqual(last["round"], 1)
            self.assertEqual(last["head"], first["head"])
        self.assertEqual(rows[0]["description"], gate.revalidation_stamp(local.REPO, PR, current))
        ledger.unlink()
        self.assertFalse(gate.review_accepted(rows[0], 1, local.REPO, PR, first))
        self.assertFalse(gate.review_accepted(rows[0], 2, local.REPO, PR, current))
        with self.assertRaisesRegex(ValueError, "Expected one Mac and VM"):
            gate.verify(current, local.REPO, PR, 1, rows, "")
        with self.assertRaisesRegex(ValueError, "unattempted"):
            command("review", "check", *opts)
        number = post(PR, first["head"], "run", "pending", "Checking run")
        original = dict(head=first["head"], attempt=number,
                        results={"demo": dict(mac=["ok"], vm=["ok"], artifact="1" * 64)})
        post(PR, first["head"], "run", "success", gate.acceptance_stamp(local.REPO, PR, first, original))
        prefix = data["body"] + "\n" + DATED
        data["body"] = prefix + gate.PREFIX + gate.json_text(original) + " -->"
        dest = self.root / ".git/carried"
        reuse = ("run", "unused", "--reuse", "--record", str(dest))
        with self.assertRaisesRegex(ValueError, "Build inputs changed"):
            command(*reuse)
        rebase("scripts/ci_proxy_queue.py", "scheduler")
        command("plan", "ci", "--revalidate")
        command("review", "ci", "--revalidate", "--reason", "Scheduler excluded from probe exports")
        updated = dict(first, **gate.revision(data))
        active = history[updated["head"]]
        post(PR, updated["head"], "run", "failure", "Incomplete run")
        with self.assertRaisesRegex(ValueError, "attempted run"):
            command(*reuse)
        active.pop(0)
        valid = data["body"]
        data["body"] = valid.replace("1" * 64, "2" * 64)
        with self.assertRaisesRegex(ValueError, "Unconfirmed"):
            command(*reuse)
        data["body"] = valid
        post(PR, first["head"], "review", "failure", "revoked")
        with self.assertRaisesRegex(ValueError, "independent approval"):
            command(*reuse)
        history[first["head"]].pop(0)
        self.assertFalse(dest.exists())
        reads = []
        for invalidate_source, message in [("receipt", "source receipt changed"), ("review", "review changed"),
                                           ("attempt", "attempted run")]:
            prior = active.copy()
            with self.assertRaisesRegex(ValueError, message):
                command(*reuse)
            self.assertFalse(dest.exists())
            self.assertEqual(active[0]["state"], "failure")
            active[:] = prior
        reads.clear()
        invalidate_source = "competing"
        with self.assertRaisesRegex(ValueError, "active attempt changed"):
            command(*reuse)
        self.assertFalse(dest.exists())
        self.assertEqual(active[0]["description"], "Competing run")
        self.assertEqual(active[0]["state"], "pending")
        active[:] = prior
        invalidate_source = False
        with patch.object(local, "exercise") as build:
            command(*reuse)
            build.assert_not_called()
        body = prefix + dest.read_text()
        self.assertIn(first["head"], gate.verify(updated, local.REPO, PR, 1, active, body))
        carried = gate.verified_evidence(updated, local.REPO, PR, 1, active, body)
        self.assertEqual(carried["source"], dict(head=first["head"], attempt=number))
        for bad in (None, {}, dict(head=updated["head"], attempt=number), dict(head=first["head"], attempt=True)):
            with self.assertRaisesRegex(ValueError, "Invalid acceptance source"):
                gate.validate(updated, dict(carried, source=bad))
        for extra in (dict(policy=["scripts/acceptance.py"]), dict(split={"source": "demo"}),
                      dict(suites=dict(updated["suites"], **{"scan-folders": ["add"]})), {}):
            restricted = dict(updated, **extra)
            stamp = gate.revalidation_stamp if extra else gate.review_stamp
            review = dict(active[2], description=stamp(local.REPO, PR, restricted))
            end = dict(active[0], description=gate.acceptance_stamp(local.REPO, PR, restricted, carried))
            with self.assertRaisesRegex(ValueError, "revalidated general"):
                gate.verify(restricted, local.REPO, PR, 1, [end, active[1], review], body)
        with patch.object(local, "revalidation", return_value=(first, "")), patch.object(local, "same_inputs", return_value=True), \
                patch.object(gate, "statuses", return_value=active), patch.object(gate, "verified_evidence", return_value=carried), \
                self.assertRaisesRegex(ValueError, "original machine observations"):
            local.reusable(PR, 1, updated, None, None, data, active[2], last)
        self.assertEqual(carried["results"], original["results"])
        self.assertEqual(carried["attempt"], active[1]["id"])
        with self.assertRaisesRegex(ValueError, "first attempt"):
            gate.verify(updated, local.REPO, PR, 1, active + [dict(active[0], state="failure")], body)
        with self.assertRaisesRegex(ValueError, "Unconfirmed"):
            gate.verify(updated, local.REPO, PR, 1, active, body.replace(first["head"], "a" * 40))
        rebase("README.md", "dispute during publication")
        command("plan", "disputed", "--revalidate")
        def dispute_on_publication(*args):
            post_id = post(*args)
            if args[3] == "pending":
                ledger.write_text(json.dumps({str(PR): dict(events=events[:2])}))
            return post_id
        with self.assertRaisesRegex(ValueError, "ask the user.*demo"):
            command("review", "disputed", *opts, publish=dispute_on_publication)
        self.assertEqual([r["state"] for r in history[data["head"]["sha"]]], ["failure", "pending"])
        ledger.unlink()
        rebase("README.md", "another guide")
        command("plan", "later", "--revalidate")
        invalidate_source = True
        with self.assertRaisesRegex(ValueError, "independent approval"):
            command("review", "later", *opts)
        self.assertEqual(history[data["head"]["sha"]][0]["state"], "failure")
        invalidate_source = False
        history[first["head"]].pop(0)
        self.write(path, "v2 \n")
        data["head"]["sha"] = self.commit()
        with self.assertRaisesRegex(ValueError, "inputs changed"):
            command("plan", "whitespace", "--revalidate")
        rebase("scripts/acceptance/demo/build.sh", "swiftc -Onone")
        with self.assertRaisesRegex(ValueError, "inputs changed"):
            command("plan", "assertions", "--revalidate")
        rebase("README.md", "new baseline")
        self.write(path, "v3\n")
        data["head"]["sha"] = self.commit()
        # A material change needs a fresh review, even from another checkout.
        with tempfile.TemporaryDirectory() as tmp:
            linked = Path(tmp) / "linked"
            self.git("worktree", "add", "-q", "--detach", str(linked), data["head"]["sha"])
            with patch.object(local, "ROOT", self.root), local.review_history(PR):
                with self.assertRaisesRegex(ValueError, "Another scope review is active"):
                    command("plan", "followup", worktree=linked)
            command("plan", "followup", worktree=linked)
            followup = (self.root / ".git/followup").read_text()
            self.assertIn(f"Follow-up round 2 after approval of {first['head']}", followup)
            self.assertIn("Check the current diff and assertions for changed coverage or regressions", followup)
            self.assertIn("Report only remaining blockers. Do not reopen optional observations", followup)
            self.assertIn(data["head"]["sha"], followup)
            self.assertIn("-v2\n+v3", followup)
            with patch.object(subprocess, "run", side_effect=reviewer):
                command("review", "followup", worktree=linked)
            with local.review_history(PR) as (_, last):
                self.assertEqual(last["round"], 2)
                self.assertEqual(last["head"], data["head"]["sha"])

    def test_follow_up_packet_locks_scope_at_any_round(self):
        self.write("App/Sources/Demo.swift", "v2\n")
        p = self.plan()
        p1 = local.packet("Check demo", p, gate.Tree(self.root, self.base), gate.Tree(self.root, p["head"]))
        self.assertIn("report these in notes, NOT gaps, and do not reject for them", p1)
        self.assertIn("set approved to true iff gaps is empty", p1)
        missing = local.packet("Check demo", p, gate.Tree(self.root, self.base), gate.Tree(self.root, p["head"]),
                               review_round=2, approved_head="0" * 40)
        self.assertIn("+v2", missing)
        self.assertNotIn("Product changes since approval", missing)
        p2 = local.packet("Check demo", p, gate.Tree(self.root, self.base), gate.Tree(self.root, p["head"]),
                          review_round=2, prior_gaps=("missing error path",))
        self.assertIn("Follow-up round 2", p2)
        self.assertIn("verify that the prior blocking gaps are resolved and check for regressions", p2)
        self.assertIn("instead of widening scope", p2)
        self.assertIn("missing error path", p2)
        p3 = local.packet("Check demo", p, gate.Tree(self.root, self.base), gate.Tree(self.root, p["head"]),
                          review_round=3, prior_gaps=("missing error path",))
        self.assertIn("Focused follow-up", p3)
        self.assertIn("block ONLY on unresolved prior gaps or regressions introduced by the latest fix", p3)
        self.assertIn("missing error path", p3)
        for rendered in (p1, p2, p3, missing):
            self.assertIn("Only [P0] and [P1] belong in gaps", rendered)
            self.assertIn("[P2] for minor recoverable issues", rendered)
            self.assertIn("[P3] for optional suggestions", rendered)
            self.assertIn("observing zero writes", rendered)
        # Also verify cross-commit follow-up (rejection on head A -> fix commit head B) through real local.packet + CLI review.
        head_a = p["head"]
        self.write("App/Sources/Demo.swift", "v3\n")
        p_b = self.plan()
        head_b = p_b["head"]
        self.assertNotEqual(head_a, head_b)
        with tempfile.TemporaryDirectory() as tmp:
            work = Path(tmp)
            prev = work / "prev-head-a.review.json"
            prev.write_text(json.dumps(dict(head=head_a, approved=False, analysis="Missing error path",
                                            gaps=["missing error path"], notes=[], coverage=[])), encoding="utf-8")
            pkt = work / "r3.packet"
            data = dict(state="open", title="Demo", body="## Intent\nCheck demo.",
                        base=dict(ref="main", sha=self.base, repo={"owner": {"id": 1}}),
                        head={"sha": head_b})
            seen = []
            statuses = []
            published_heads = []
            native = subprocess.run

            def run_codex(command, **kwargs):
                if command[0] != "codex":
                    return native(command, **kwargs)
                seen.append(kwargs["input"])
                command[command.index("--output-last-message") + 1].write_text(json.dumps(dict(
                    head=head_b, approved=True, analysis="Resolved.", gaps=[], notes=["[P2] Minor note"],
                    coverage=[dict(case="demo/ok", observation="Checked"),
                              dict(case="@release/demo", observation="swiftc -O")],
                )))

            def post(pr, head, stage, state, desc):
                published_heads.append(head)
                statuses.insert(0, dict(context=gate.context(pr, stage), id=len(statuses) + 1,
                                        state=state, owner=1, description=desc))
                return statuses[0]["id"]

            with patch.object(local, "ROOT", self.root), patch.object(local, "GIT", ["git", "-C", self.root]), \
                    patch.object(local, "require_protocol"), \
                    patch.object(gate, "request", return_value=(data, ["App/Sources/Demo.swift"])), \
                    patch.object(gate, "statuses", side_effect=lambda *_: statuses), \
                    patch.object(gate, "gh", side_effect=lambda path, *_: "1" if path == "user" else json.dumps(data)), \
                    patch.object(local, "output", return_value=""), \
                    patch.object(local, "publish", side_effect=post), \
                    patch.object(subprocess, "run", side_effect=run_codex), patch("builtins.print"):
                with patch("sys.argv", ["acceptance", "plan", "--pr", str(PR), "--round", "3",
                                        "--previous-verdict", str(prev), "--packet", str(pkt)]):
                    local.main()
                with patch("sys.argv", ["acceptance", "review", "--pr", str(PR), "--round", "3",
                                        "--previous-verdict", str(prev), "--packet", str(pkt)]):
                    local.main()
            self.assertEqual(len(seen), 1)
            self.assertIn("Focused follow-up", seen[0])
            self.assertIn("missing error path", seen[0])
            self.assertIn(head_b, seen[0])
            self.assertIn("report these in notes, NOT gaps, and do not reject for them", seen[0])
            self.assertEqual(set(published_heads), {head_b})
            self.assertEqual(statuses[0]["state"], "success")
            expected_plan = dict(p_b, **gate.revision(data))
            self.assertEqual(statuses[0]["description"], gate.review_stamp(local.REPO, PR, expected_plan))
        with self.assertRaisesRegex(ValueError, "requires prior blocking gaps"):
            local.packet("Check demo", p, gate.Tree(self.root, self.base), gate.Tree(self.root, p["head"]),
                         review_round=4)
        with self.assertRaisesRegex(ValueError, "requires prior blocking gaps"):
            local.packet("Check demo", p, gate.Tree(self.root, self.base), gate.Tree(self.root, p["head"]),
                         review_round=3)
        with self.assertRaisesRegex(ValueError, "Round 1"):
            local.packet("Check demo", p, gate.Tree(self.root, self.base), gate.Tree(self.root, p["head"]),
                         review_round=1, prior_gaps=("x",))


if __name__ == "__main__":
    unittest.main()
