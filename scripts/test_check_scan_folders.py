#!/usr/bin/env python3
"""Real signatures and simulated PR responses for the scan-folder gate."""

import json
from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest.mock import patch

import check_scan_folders as gate

HEAD = "1" * 40
REPO = "example/updater"
PR = 17
PICKER = "App/Sources/Settings/FoldersSettingsPage.swift"
DISCOVERY = "DuoUpdaterCore/Sources/DuoUpdaterCore/CLITools/CLIScanFolders.swift"
PROSE = """## Real-machine verification (2026-12-11)
- CLI list worked
- Unit tests passed
Real-machine: not needed — refactor
"""


class ScanFoldersTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.key = subprocess.check_output(["openssl", "ecparam", "-name", "prime256v1", "-genkey", "-noout"])
        der = subprocess.check_output(["openssl", "pkey", "-pubout", "-outform", "DER"], input=cls.key)
        cls.public = der.hex()

    def receipt(self, lane, sha=HEAD, run="a" * 32, app="b" * 64, cli="c" * 64, result="pass"):
        payload = f"{lane} {sha} {run} {app} {cli} {result}"
        with tempfile.TemporaryDirectory() as directory:
            message = Path(directory) / "input"
            message.write_text(f"duo-scan-folders-v1 {REPO} {PR} {payload}")
            sig = subprocess.check_output([
                "openssl", "dgst", "-sha256", "-sign", "/dev/stdin", str(message),
            ], input=self.key)
        return f"<!-- duo-scan-folders-v1 {payload} {sig.hex()} -->\n"

    def allows(self, body, repo=REPO, pr=PR, key=None):
        return gate.evaluate(repo, pr, HEAD, body, self.public if key is None else key)[0]

    def test_two_current_results_required_even_with_prose(self):
        mac, vm = self.receipt("mac"), self.receipt("vm")
        self.assertTrue(self.allows(PROSE + vm + mac))
        for invalid in ("", mac, vm, mac + mac, mac + vm + vm, mac + self.receipt("vm", result="fail"),
                        mac + self.receipt("vm", sha="2" * 40), mac + vm[:-6], mac + vm.replace("vm", "other")):
            self.assertFalse(self.allows(PROSE + invalid))

    def test_cannot_reuse_or_edit_receipts(self):
        both = self.receipt("mac") + self.receipt("vm")
        self.assertFalse(self.allows(both, repo="another/updater"))
        self.assertFalse(self.allows(both, pr=PR + 1))
        self.assertFalse(self.allows(both, key=""))
        self.assertFalse(self.allows(both, key="d" * 182))
        self.assertFalse(self.allows(both.replace("c" * 64, "d" * 64)))
        failed = self.receipt("vm", result="fail")
        self.assertFalse(self.allows(self.receipt("mac") + failed.replace("fail", "pass")))
        for mismatch in (dict(app="0" * 64), dict(cli="0" * 64), dict(run="0" * 32)):
            self.assertFalse(self.allows(self.receipt("mac") + self.receipt("vm", **mismatch)))

    def test_scope_and_incomplete_files(self):
        def check(name, old=None, count=1, head=HEAD, after=HEAD, body=PROSE):
            data = {"body": body, "head": {"sha": head, "ref": "release/example"}, "changed_files": count}
            with patch.object(gate, "gh", side_effect=[json.dumps(data), json.dumps([name, old]), after]):
                return gate.check(REPO, PR, HEAD, self.public)[0]

        self.assertTrue(check("docs/two words.md"))
        self.assertTrue(check(PICKER, body=self.receipt("mac") + self.receipt("vm")))
        self.assertFalse(check(PICKER))
        self.assertFalse(check(DISCOVERY))
        self.assertFalse(check("docs/new name", old=DISCOVERY))
        self.assertFalse(check("scripts/scan-folders/main.swift"))
        self.assertFalse(check(".github/workflows/real-machine.yml"))
        self.assertFalse(check("README.md", count=3001))
        self.assertFalse(check("README.md", head="0" * 40))
        self.assertFalse(check("README.md", after="0" * 40))


if __name__ == "__main__":
    unittest.main()
