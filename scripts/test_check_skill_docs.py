#!/usr/bin/env python3
"""Tests for scripts/check_skill_docs.py."""

import os
import stat
import sys
import tempfile
import unittest

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import check_skill_docs


def write(root, rel, content, executable=False):
    path = os.path.join(root, rel)
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w", encoding="utf-8") as handle:
        handle.write(content)
    if executable:
        os.chmod(path, os.stat(path).st_mode | stat.S_IXUSR)


def make_fixture(root):
    source = (
        "public struct Demo {\n"
        "    public init(\n"
        "        bundleID: String,\n"
        "        url: URL\n"
        "    ) {}\n"
        "}\n"
    )
    write(root, "src/Demo.swift", source)
    ref = "Initializer takes **2** parameters.\nSee [sibling](../../app-audit/SKILL.md).\n"
    skill = "# App audit\nSee [ref](references/extra.md).\n"
    extra = "# Extra\n"
    script = "#!/bin/sh\necho ok\n"
    for prefix in (".claude/skills", ".agents/skills"):
        write(root, f"{prefix}/fragile-recipe/references/demo.md", ref)
        write(root, f"{prefix}/app-audit/SKILL.md", skill)
        write(root, f"{prefix}/app-audit/references/extra.md", extra)
        write(root, f"{prefix}/coverage-discovery/scripts/helper.sh", script, executable=True)
    return [
        (".claude/skills/fragile-recipe/references/demo.md",
         "src/Demo.swift",
         "public init(\n        bundleID: String,\n        url: URL"),
    ]


class CheckSkillDocsTests(unittest.TestCase):
    def test_clean_mirrored_fixture_passes(self):
        with tempfile.TemporaryDirectory() as tmp:
            counted = make_fixture(tmp)
            problems, mirrored, counts = check_skill_docs.check(tmp, counted=counted)
            self.assertEqual(problems, [])
            self.assertEqual(mirrored, 4)
            self.assertEqual(counts, ["2"])

    def test_missing_skill_file_in_agents_fails(self):
        with tempfile.TemporaryDirectory() as tmp:
            counted = make_fixture(tmp)
            os.remove(os.path.join(tmp, ".agents/skills/app-audit/SKILL.md"))
            problems, _, _ = check_skill_docs.check(tmp, counted=counted)
            self.assertTrue(any(".agents/skills/app-audit/SKILL.md: missing" in p for p in problems))

    def test_drifted_content_in_non_fragile_skill_fails(self):
        with tempfile.TemporaryDirectory() as tmp:
            counted = make_fixture(tmp)
            write(tmp, ".agents/skills/app-audit/references/extra.md", "# Drifted\n")
            problems, _, _ = check_skill_docs.check(tmp, counted=counted)
            self.assertTrue(any("has drifted from" in p for p in problems))

    def test_executable_bit_mismatch_fails(self):
        with tempfile.TemporaryDirectory() as tmp:
            counted = make_fixture(tmp)
            target = os.path.join(tmp, ".agents/skills/coverage-discovery/scripts/helper.sh")
            os.chmod(target, os.stat(target).st_mode & ~stat.S_IXUSR)
            problems, _, _ = check_skill_docs.check(tmp, counted=counted)
            self.assertTrue(any("executable bit disagrees" in p for p in problems))

    def test_broken_relative_markdown_link_fails(self):
        with tempfile.TemporaryDirectory() as tmp:
            counted = make_fixture(tmp)
            broken = "# App audit\nSee [missing](references/does-not-exist.md).\n"
            for prefix in (".claude/skills", ".agents/skills"):
                write(tmp, f"{prefix}/app-audit/SKILL.md", broken)
            problems, _, _ = check_skill_docs.check(tmp, counted=counted)
            self.assertTrue(any("broken relative link `references/does-not-exist.md`" in p for p in problems))

    def test_extra_file_in_agents_fails(self):
        with tempfile.TemporaryDirectory() as tmp:
            counted = make_fixture(tmp)
            write(tmp, ".agents/skills/app-audit/references/orphan.md", "# Orphan\n")
            problems, _, _ = check_skill_docs.check(tmp, counted=counted)
            self.assertTrue(any(".claude/skills/app-audit/references/orphan.md: missing" in p for p in problems))

    def test_empty_trees_fail_vacuity_gate(self):
        with tempfile.TemporaryDirectory() as tmp:
            problems, mirrored, _ = check_skill_docs.check(tmp, counted=[])
            self.assertEqual(mirrored, 0)
            self.assertTrue(any("share no files" in p for p in problems))

    def test_parameter_count_drift_fails(self):
        with tempfile.TemporaryDirectory() as tmp:
            counted = make_fixture(tmp)
            stale = "Initializer takes **9** parameters.\n"
            for prefix in (".claude/skills", ".agents/skills"):
                write(tmp, f"{prefix}/fragile-recipe/references/demo.md", stale)
            problems, _, _ = check_skill_docs.check(tmp, counted=counted)
            self.assertTrue(any("takes 9 parameters" in p and "declares 2" in p for p in problems))


if __name__ == "__main__":
    unittest.main()
