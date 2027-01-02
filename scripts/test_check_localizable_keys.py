"""Exercise table identity, acceptance ownership and compiled language files."""

import json
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest
from unittest.mock import patch

import check_localizable_keys as keys


class Tables(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name).resolve()
        self.catalog = self.root / "App/Resources/Localizable.xcstrings"
        self.catalog.parent.mkdir(parents=True)
        self.feature = self.catalog.with_name("Inventory.xcstrings")
        self.scripts = self.root / "scripts"
        for name, value in [("REPO", self.root), ("CATALOG", self.catalog)]:
            replace = patch.object(keys, name, value)
            replace.start()
            self.addCleanup(replace.stop)
        self.write_table(self.catalog, "Refresh")
        self.write_table(self.feature, "Cached %@")
        self.emit("List", "Localizable", "Refresh")
        self.emit("Remote", "Inventory", "Cached %@")
        self.map("scan-folders", "List")
        self.map("acceptance/remote", "Remote", self.feature)

    def write_table(self, path, key, locales=("de",), source="en"):
        translations = {locale: {"stringUnit": {"state": "translated", "value": key}} for locale in locales}
        path.write_text(json.dumps(dict(sourceLanguage=source, version="1.0",
                                        strings={key: dict(localizations=translations)})))

    def emit(self, name, table, key):
        folder = self.root / "Build/Intermediates.noindex/App.build/Debug/Objects"
        folder.mkdir(parents=True, exist_ok=True)
        source = self.root / f"App/Sources/{name}.swift"
        (folder / (name + ".stringsdata")).write_text(
            json.dumps(dict(source=str(source), tables={table: [dict(key=key)]})))

    def map(self, suite, name, *tables):
        folder = self.scripts / suite
        folder.mkdir(parents=True, exist_ok=True)
        paths = [f"App/Sources/{name}.swift", *(str(p.relative_to(self.root)) for p in tables)]
        (folder / "TEST_MAPPING").write_text(json.dumps(dict(paths=paths, presubmit=["check"])))

    def check(self, code, detail=""):
        with patch("builtins.print") as output:
            self.assertEqual(keys.check(self.root), code)
            self.assertIn(detail, str(output.call_args_list))

    def test_same_spelling_in_a_different_table_cannot_satisfy_a_lookup(self):
        self.check(0)
        self.emit("Remote", "Localizable", "Cached %@")
        self.check(1, "Localizable: 'Cached %@'")
        self.emit("Remote", "Other", "Cached %@")
        self.check(1, "Other: 'Cached %@'")
        self.emit("Remote", "Inventory", "Cached %lld")
        self.check(1, "Inventory: 'Cached %lld'")
        self.emit("Remote", "Other", "%@")
        self.check(1, "Other: '%@'")

    def test_nested_catalog_cannot_bypass_the_top_level_format_and_shipping_checks(self):
        nested = self.feature.parent / "Folder" / self.feature.name
        nested.parent.mkdir()
        self.feature.rename(nested)
        with self.assertRaisesRegex(SystemExit, "App/Resources"):
            keys.check(self.root)

    def test_every_caller_and_every_suite_must_be_mapped_including_the_pilot(self):
        self.emit("Another", "Inventory", "Cached %@")
        self.check(1, "Another.swift")
        self.map("acceptance/another", "Another")
        self.check(1, "Another.swift")
        self.map("acceptance/another", "Another", self.feature)
        self.check(0)
        self.map("scan-folders", "Another")
        self.check(1, "Another.swift")
        self.map("scan-folders", "Another", self.feature)
        self.check(0)

    def test_missing_extra_and_changed_source_languages(self):
        for locales, language in [((), "en"), (("de", "ko"), "en"), (("de",), "ja")]:
            with self.subTest(locales=locales, language=language):
                self.write_table(self.feature, "Cached %@", locales, language)
                self.check(1, "Inventory.xcstrings")
        self.write_table(self.feature, "Cached %@", ("en", "de"))
        self.check(0)

    def test_translations_need_content_even_when_the_language_is_present(self):
        data = json.loads(self.feature.read_text())
        locales = data["strings"]["Cached %@"]["localizations"]

        def check(value, code):
            locales["de"] = value
            self.feature.write_text(json.dumps(data))
            self.check(code, "complete translation" if code else "")

        unit = locales["de"]
        for missing in [{}, {"stringUnit": {}}, {"stringUnit": {"state": "needs_review", "value": "Entwurf"}},
                        {"stringUnit": {"state": "translated", "value": ""}},
                        {"stringUnit": {"state": "translated", "value": "  "}}]:
            with self.subTest(missing=missing):
                check(missing, 1)
        for forms, code in [({}, 1), ({"one": unit}, 1), ({"one": {}, "other": unit}, 1),
                            ({"one": unit, "other": unit}, 0)]:
            plural = {"variations": {"plural": forms}}
            check(plural, code)
            check({**unit, "substitutions": {"count": plural}}, code)

    @unittest.skipUnless(shutil.which("xcrun"), "Xcode string catalog compiler")
    def test_shipping_check_requires_the_compiled_feature_table_for_each_translation(self):
        verify = self.scripts / "verify-localizations.sh"
        shutil.copy(Path(__file__).with_name(verify.name), verify)
        app = self.root / "Test App.app"
        resources = app / "Contents/Resources"
        resources.mkdir(parents=True)
        self.write_table(self.catalog, "Refresh", ("de", "en"))
        for table in (self.catalog, self.feature):
            subprocess.run(["xcrun", "xcstringstool", "compile", table, "-o", resources], check=True)

        def run():
            return subprocess.run(["/bin/bash", verify, app], text=True, capture_output=True)

        ok = run()
        self.assertEqual(ok.returncode, 0, ok.stderr)
        translated = resources / "de.lproj/Inventory.strings"
        translated.write_bytes(b"")
        self.assertIn("de.lproj/Inventory.strings", run().stderr)
        translated.unlink()
        self.assertNotEqual(run().returncode, 0)


if __name__ == "__main__":
    unittest.main()
