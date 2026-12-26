"""Replay the issue tracker handoff with a local baseline."""
import json
from pathlib import Path
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
WORKFLOW = ROOT / ".github/workflows/install-verify.yml"


class InstallVerifyWorkflowTests(unittest.TestCase):
    def test_detaches_only_legacy_open_pointers(self):
        workflow = WORKFLOW.read_text(encoding="utf-8")
        self.assertNotIn("issues: write", workflow)
        self.assertNotIn("duo reconcile", workflow)
        self.assertIn("install-findings.json", workflow.split("name: Upload report")[1])
        step = workflow.split("name: Detach legacy installer issue references")[1].split("run: |")[1]
        command = step.strip().splitlines()[0]
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            (root / "scripts").symlink_to(ROOT / "scripts")
            (root / "verify").mkdir()
            path = root / "verify/install-baseline.json"
            closed = dict(issueNumber=1, closedAt="2026-12-10T12:00:00Z")
            failed = dict(lastSignature="install.resolve", consecutiveActionable=3)
            path.write_text(json.dumps(dict(schemaVersion=1, entries={
                "install:a": dict(failed, issueNumber=9), "install:b": closed, "install:c": {}})))
            for _ in range(2):
                subprocess.run(["bash", "-ec", command], cwd=root, check=True)
                self.assertEqual(json.loads(path.read_text())["entries"],
                                 {"install:a": failed, "install:b": closed, "install:c": {}})
            path.write_text("{}")
            result = subprocess.run(["bash", "-ec", command], cwd=root, capture_output=True)
            self.assertNotEqual(result.returncode, 0)
            self.assertEqual(path.read_text(), "{}")


if __name__ == "__main__":
    unittest.main()
