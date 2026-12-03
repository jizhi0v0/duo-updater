import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

from self_changelog import PUBLISHED, check_notes, sections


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
                "## 1.1.0-beta.1\n\n### Fixed\n\n- Can reopen notes.\n\n## 1.0.0\n\nOld notes")
            (root / "changelog/de.md").write_text("## 1.0.0\n\nAlte Notizen")
            command = [sys.executable, str(script), directory, "1.1.0-beta.1",
                       "--published-at", "2026-12-03T00:30:00+08:00", "--notes-file", str(root / "sparkle.md")]
            for _ in range(2):
                subprocess.run(command, check=True)
                self.assertEqual((root / "sparkle.md").read_text(), "### Fixed\n\n- Can reopen notes.\n")
                self.assertEqual((published / "de.md").read_text(),
                                 "# Changelog\n\n## [1.1.0-beta.1] - 2026-12-02\n\n### Fixed\n\n"
                                 "- Can reopen notes.\n\n## [1.0.0] - 2026-12-01\n\nAlte Notizen\n")

            (root / "changelog/de.md").write_text("## 1.1.0-beta.1\n\n### Behoben\n\n- Notizen öffnen.\n\n## 1.0.0\n\nAlte Notizen")
            subprocess.run(command[:4] + ["--refresh"], check=True)
            self.assertIn("## [1.1.0-beta.1] - 2026-12-02\n\n### Behoben", (published / "de.md").read_text())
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

    def test_rejects_uncategorized_or_empty_sections(self):
        for body in ("", "Bump dependency", "### Other\n- Item", "### Fixed\n### Added\n- Item",
                     "### Fixed\n- First\n### Added\n- Second"):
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
