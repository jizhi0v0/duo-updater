import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

from self_changelog import HEADINGS, PUBLISHED, check_notes, sections


class PublishedHistory(unittest.TestCase):
    def test_release_and_retry(self):
        script = Path(__file__).with_name("self_changelog.py")
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            published = root / "changelog/published"
            published.mkdir(parents=True)
            (published / "en.md").write_text("## [1.0.0] - 2026-12-01\n\nOld notes\n")
            (root / "CHANGELOG.md").write_text(
                "## [Unreleased]\n\nDraft\n\n## 1.2.0\n\nFuture\n\n"
                "## 1.1.0-beta.1\n\n### Fixes\n\n- Can reopen notes.\n\n## 1.0.0\n\nOld notes")
            (root / "changelog/de.md").write_text("## 1.0.0\n\nAlte Notizen")
            command = [sys.executable, str(script), directory, "1.1.0-beta.1",
                       "--published-at", "2026-12-03T00:30:00+08:00", "--notes-file", str(root / "sparkle.md")]
            for _ in range(2):
                subprocess.run(command, check=True)
                self.assertEqual((root / "sparkle.md").read_text(), "### Fixes\n\n- Can reopen notes.\n")
                self.assertEqual((published / "de.md").read_text(),
                                 "# Changelog\n\n## [1.1.0-beta.1] - 2026-12-02\n\n### Fixes\n\n"
                                 "- Can reopen notes.\n\n## [1.0.0] - 2026-12-01\n\nAlte Notizen\n")

            (root / "changelog/de.md").write_text("## 1.1.0-beta.1\n\n### Fehlerbehebungen\n\n- Notizen öffnen.\n\n## 1.0.0\n\nAlte Notizen")
            subprocess.run(command[:4] + ["--refresh"], check=True)
            self.assertIn("## [1.1.0-beta.1] - 2026-12-02\n\n### Fehlerbehebungen", (published / "de.md").read_text())
            override = root / "override.md"
            override.write_text("")
            supplied = command[:4] + ["--check-file", str(override)]
            self.assertNotEqual(subprocess.run(supplied, capture_output=True).returncode, 0)
            override.write_text((root / "sparkle.md").read_text())
            subprocess.run(supplied, check=True)
            stale = root / "destination"
            stale.mkdir()
            (stale / "en.md").write_text("## [1.2.9] - 2026-12-04\n\nPublished from another checkout.")
            preflight = subprocess.run(command[:4] + ["--publish-to", str(stale)], capture_output=True, text=True)
            self.assertNotEqual(preflight.returncode, 0)
            self.assertIn("missing published versions", preflight.stderr)

    def test_localized_layout_and_publication_boundary(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            published = root / "changelog/published"
            published.mkdir(parents=True)
            old = "## [1.0] - 2026-01-01\n\n### Added\n- Old.\n"
            (published / "en.md").write_text(old)
            notes = "### New Features\n- Search.\n### Changes\n- New default."
            (root / "CHANGELOG.md").write_text(
                f"## 1.1\n{notes}\n## 1.0\n### Added\n- Old.\n")
            zh = root / "changelog/zh-Hans.md"
            translated = "## 1.1\n### 新功能\n- 搜索。\n### 变更\n- 默认值。\n## 1.0\n### 新增\n- 旧版。\n"
            zh.write_text(translated.replace("新功能", "优化"))
            output = root / "notes.md"
            command = [sys.executable, str(Path(__file__).with_name("self_changelog.py")), directory]
            publish = command + ["1.1", "--published-at", "2026-02-01T12:00:00Z", "--notes-file", str(output)]
            result = subprocess.run(publish, capture_output=True, text=True)
            self.assertNotEqual(result.returncode, 0)
            self.assertIn("categories or bullet counts differ", result.stderr)
            self.assertFalse(output.exists())
            self.assertEqual((published / "en.md").read_text(), old)
            zh.write_text(translated)
            subprocess.run(publish, check=True)
            self.assertEqual(output.read_text(), notes + "\n")
            subprocess.run(command + ["1.0", "--refresh"], check=True)
            self.assertEqual((published / "zh-Hans.md").read_text(),
                             "# Changelog\n\n## [1.1] - 2026-02-01\n\n### 新功能\n- 搜索。\n### 变更\n"
                             "- 默认值。\n\n## [1.0] - 2026-01-01\n\n### 新增\n- 旧版。\n")

    def test_refresh_shared_historical_headings(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            published = root / "changelog/published"
            published.mkdir(parents=True)
            for locale, path, removal, security in (
                ("en", "CHANGELOG.md", "Removed", "Security  "),
                ("de", "changelog/de.md", "Entfallen", "Schutz"),
            ):
                body = f"### {security}\n- A."
                notes = f"## 1.1\n\n{body}\n\n## 1.0\n\n### {removal}\n- B.\n{body}\n"
                (root / path).write_text(notes)
                history = notes.replace("## 1.1", "## [1.1] - 2026-02-01").replace("## 1.0", "## [1.0] - 2026-01-01")
                (published / f"{locale}.md").write_text("# Changelog\n\n" + history)
            command = [sys.executable, str(Path(__file__).with_name("self_changelog.py")), directory]
            before = (published / "de.md").read_bytes()
            for version in ("1.0", "1.1"):
                subprocess.run(command + [version, "--refresh"], check=True)
                self.assertEqual((published / "de.md").read_bytes(), before)
            # Shared headings must not let a new mistranslation through on retry.
            (root / "changelog/de.md").write_text(notes.replace("Schutz", "Änderungen"))
            self.assertNotEqual(subprocess.run(command + ["1.1", "--refresh"], capture_output=True).returncode, 0)
            self.assertEqual((published / "de.md").read_bytes(), before)

    def test_all_locales_cover_the_release_sections(self):
        locales = {p.stem for p in (Path(__file__).resolve().parents[1] / "changelog").glob("*.md")}
        self.assertEqual(set(HEADINGS), locales | {"en"})
        english = ("Upgrade Notes", "Highlights", "New Features", "Improvements", "Changes",
                   "New App Support", "Fixes", "Security", "Deprecated", "Removed")
        def layout(locale, titles):
            return check_notes("\n".join(f"### {title}\n- Item" for title in titles), locale=locale)
        for locale, titles in HEADINGS.items():
            self.assertEqual(layout(locale, titles), layout("en", english))

    def test_highlights_limit(self):
        self.assertEqual(check_notes("### 本次亮点\n" + "- 项目\n" * 3, locale="zh-Hans"),
                         check_notes("### Highlights\n" + "- Benefit\n" * 3))
        with self.assertRaisesRegex(ValueError, "three highlights"):
            check_notes("### Highlights\n" + "- Benefit\n" * 4)

    def test_rejects_uncategorized_or_empty_sections(self):
        for body in ("", "Bump dependency", "### Other\n- Item", "### Added\n- Item",
                     "### Changes\n- First\n### Changes\n- Second", "### Fixes\n### New Features\n- Item",
                     "### Fixes\n- First\n### New Features\n- Second"):
            with self.subTest(body=body), self.assertRaises(ValueError):
                check_notes(body)

    def test_published_locales_match_english_dates_and_source_prose(self):
        root = Path(__file__).resolve().parents[1]
        published = root / "changelog/published"
        english = sections(root / "CHANGELOG.md")
        locales = {"en": english}
        locales.update({p.stem: sections(p) for p in (root / "changelog").glob("*.md")})
        dates = PUBLISHED.findall((published / "en.md").read_text())
        self.assertTrue(dates)
        for locale, translations in locales.items():
            parts = PUBLISHED.split((published / f"{locale}.md").read_text())
            self.assertEqual(list(zip(parts[1::3], [d or "" for d in parts[2::3]])), dates)
            for version, prose in zip(parts[1::3], parts[3::3]):
                self.assertEqual(prose.strip(), translations.get(version) or english[version])


if __name__ == "__main__":
    unittest.main()
