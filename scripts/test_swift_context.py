#!/usr/bin/env python3
"""Exercise the CLI with a real Swift parser and an isolated Git repository."""

import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest


SOURCE = '''func show(
    _ value: String
) {
    print("花 } {", value)
}
func other() {}
func show(_ i: Int) { print(i) }
'''


@unittest.skipUnless(shutil.which("swiftc"), "requires swiftc")
class SwiftContextTests(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.root = Path(directory.name)
        self.script = self.root / "scripts/swift_context.py"
        self.script.parent.mkdir()
        shutil.copyfile(Path(__file__).with_name(self.script.name), self.script)
        self.file = self.root / "Sample.swift"
        self.file.write_text(SOURCE, encoding="utf-8")

    def cli(self, *args):
        return subprocess.run(
            [sys.executable, self.script, *args, self.file.name, "show"],
            cwd=self.script.parent, capture_output=True,
        )

    def test_overloads_and_exact_byte_limit(self):
        expected = ("// show L1-5\n" + SOURCE.replace("func other() {}\n", "// show L7-7\n")).encode()
        result = self.cli("--max-bytes", str(len(expected)))
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stdout, expected)
        short = self.cli("--max-bytes", str(len(expected) - 1))
        self.assertNotEqual(short.returncode, 0)
        self.assertEqual(short.stdout, b"")
        self.assertIn(b"L1-5", short.stderr)
        self.assertIn(b"L7-7", short.stderr)
        self.assertIn(b"--max-bytes", short.stderr)
        self.assertNotIn(b"print(", short.stderr)

    def test_no_partial_output(self):
        for source, message in [
            ("func other() {}", b"not found"),
            (SOURCE + "func broken() {", b"parse failed"),
        ]:
            with self.subTest(message=message):
                self.file.write_text(source, encoding="utf-8")
                result = self.cli()
                self.assertNotEqual(result.returncode, 0)
                self.assertEqual(result.stdout, b"")
                self.assertIn(message, result.stderr)

    def test_same_line_siblings_do_not_consume_the_budget(self):
        source = 'func before() { print("花") }; func show() {}; func after() {}\n'
        self.file.write_text(source, encoding="utf-8")
        expected = b"// show L1-1\nfunc show() {}\n"
        result = self.cli("--max-bytes", str(len(expected)))
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stdout, expected)

    def test_shared_line_modifiers_and_exact_byte_limit(self):
        methods = [
            "private static func show() {}",
            "private func show(_ i: Int) {}",
            "@MainActor private func show(_ s: String) {}",
            '@available(*, deprecated, message: "花; }") @MainActor private func show(_ b: Bool) {}',
        ]
        source = "class Model { " + "; ".join(methods) + "; private func other() {} }"
        self.file.write_text(source, encoding="utf-8")
        expected = "".join(f"// show L1-1\n{method}\n" for method in methods).encode()
        result = self.cli("--max-bytes", str(len(expected)))
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stdout, expected)
        short = self.cli("--max-bytes", str(len(expected) - 1))
        self.assertNotEqual(short.returncode, 0)
        self.assertEqual(short.stdout, b"")
        self.assertIn(f"--max-bytes {len(expected)}".encode(), short.stderr)

    def test_type_methods_retain_their_modifiers(self):
        source = """class Model {
    private static func show(_ number: Int) {}
    class func show(_ name: String) {}
}
"""
        self.file.write_text(source)
        result = self.cli()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stdout, b"// show L2-2\n    private static func show(_ number: Int) {}\n"
                                        b"// show L3-3\n    class func show(_ name: String) {}\n")

    def test_conditional_overload_is_included_or_reported(self):
        source = SOURCE + "#if NEVER_DEFINED\nfunc show() {}\n#endif"
        self.file.write_text(source, encoding="utf-8")
        result = self.cli()
        if result.returncode:
            self.assertEqual(result.stdout, b"")
            self.assertIn(b"branches", result.stderr)
        else:
            self.assertIn(b"func show() {}", result.stdout)
            self.assertIn(b"print(i)", result.stdout)

    def test_revision_leaves_dirty_file_intact(self):
        def git(*args):
            return subprocess.check_output(
                ["git", "-c", "user.name=Fixture", "-c", "user.email=test@example.invalid",
                 "-c", "core.hooksPath=/dev/null", *args], cwd=self.root,
                env={k: v for k, v in os.environ.items() if not k.startswith("GIT_")},
            )

        git("init", "-q")
        git("add", self.file.name)
        git("commit", "--no-gpg-sign", "-qm", "fixture")
        dirty = b"func show() { print(123) }\n"
        self.file.write_bytes(dirty)
        before = git("status", "--porcelain")
        self.assertIn(b" M Sample.swift", before)
        self.assertEqual(self.cli().stdout, b"// show L1-1\n" + dirty)
        committed = self.cli("--rev", "HEAD")
        self.assertEqual(committed.returncode, 0, committed.stderr)
        self.assertIn(b"print(i)", committed.stdout)
        self.assertNotIn(b"print(123)", committed.stdout)
        self.assertEqual(self.file.read_bytes(), dirty)
        self.assertEqual(git("status", "--porcelain"), before)


if __name__ == "__main__":
    unittest.main()
