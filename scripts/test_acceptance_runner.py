#!/usr/bin/env python3
"""Exercise the supervised commands without contacting GitHub or a signing machine."""

import hashlib
import json
import os
from pathlib import Path
import plistlib
import subprocess
import tempfile
import unittest
from unittest.mock import Mock, patch
import zipfile

import acceptance as local
import check_acceptance_coverage as gate


class Commands(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.work = Path(self.temp.name)
        self.pr = 4
        self.head = "c" * 40
        self.data = dict(state="open", title="Add folders", body="## Intent\r\nAdd a folder.\r\nKeep existing ones.",
                         base=dict(sha="b" * 40, repo={"owner": {"id": 1}}), head={"sha": self.head})
        self.scope = dict(suites={"folders": ["add"]}, policy=[], files=[], **gate.revision(self.data))
        self.status = []
        self.raises = False
        self.unreachable = False

    def post(self, pr, head, stage, state, description):
        self.assertEqual((pr, head), (self.pr, self.head))
        if self.raises and state == "success":
            raise OSError("Could not post result")
        num = len(self.status) + 1
        self.status.insert(0, dict(context=gate.context(pr, stage), id=num,
                                   state=state, owner=1, description=description))
        return num

    def command(self, *args):
        def api(path, *opts):
            if path == "user":
                return "1"
            self.assertTrue(path.endswith("/pulls/4"))
            return json.dumps(self.data)

        def history(*args):
            if self.unreachable:
                raise OSError("unreachable")
            return self.status

        with patch("sys.argv", ["acceptance", *args, "--pr", str(self.pr)]), patch("builtins.print"), \
                patch.object(gate, "Tree", return_value=Mock(sha=self.head)), \
                patch.object(gate, "request", return_value=(self.data, ["App/Sources/Test.swift"])), \
                patch.object(local, "require_protocol"), \
                patch.object(gate, "plan", return_value=dict(self.scope)), \
                patch.object(gate, "statuses", side_effect=history), patch.object(gate, "gh", side_effect=api), \
                patch.object(local, "output", return_value=""), patch.object(local, "publish", side_effect=self.post), \
                patch.object(local, "packet", side_effect=lambda goal, *_: goal + "\nDiff and assertions"):
            local.main()

    def test_multiline_packet_to_independent_review(self):
        path = self.work / "input"
        self.command("plan", "--packet", str(path))
        original = path.read_bytes()

        def reviewer(command, *, cwd, input, **kwargs):
            self.assertEqual(command[:2], ["codex", "exec"])
            self.assertIn("--ephemeral", command)
            self.assertEqual(command[command.index("--sandbox") + 1], "read-only")
            self.assertEqual(input.encode(), original)
            output = command[command.index("--output-last-message") + 1]
            self.assertEqual(output.parent, cwd)
            output.write_text(answer)

        with patch.object(subprocess, "run", side_effect=reviewer) as process:
            path.write_bytes(original + b"changed")
            with self.assertRaisesRegex(ValueError, "exact packet"):
                self.command("review", "--packet", str(path))
            process.assert_not_called()
            self.assertFalse(self.status)
            path.write_bytes(original)
            answer = "invalid JSON"
            with self.assertRaises(json.JSONDecodeError):
                self.command("review", "--packet", str(path))
            self.assertEqual(self.status[0]["state"], "failure")
            answer = json.dumps(dict(head=self.head, approved=True, analysis="Check a visible row.", gaps=[],
                                     coverage=[dict(case="folders/add", observation="Row appears after add.")]))
            self.command("review", "--packet", str(path))
            self.assertEqual(process.call_count, 2)
            self.assertEqual(self.status[0]["state"], "success")
            self.assertEqual(self.status[0]["description"], gate.review_stamp(local.REPO, self.pr, self.scope))

    def test_write_or_publication_failure_can_never_complete_a_run(self):
        self.post(self.pr, self.head, "review", "success", gate.review_stamp(local.REPO, self.pr, self.scope))
        path = self.work / "record"

        def observe(plan, vm, number):
            return dict(head=self.head, attempt=number,
                        results={"folders": dict(artifact="1" * 64, mac=["add"], vm=["add"])})

        def run():
            self.command("run", "--vm", "vm", "--record", str(path))

        with patch.object(local, "exercise", side_effect=observe):
            with patch.object(os, "fsync", side_effect=OSError("disk full")), self.assertRaisesRegex(OSError, "disk full"):
                run()
            self.assertFalse(path.exists())
            self.assertEqual(self.status[0]["state"], "failure")
            self.raises = True
            with self.assertRaisesRegex(OSError, "post result"):
                run()
            self.assertFalse(path.exists())
            self.assertEqual(self.status[0]["state"], "failure")
            self.raises = False
            run()
            self.assertIn("verified", gate.verify(self.scope, local.REPO, self.pr, 1, self.status, path.read_text()))

    def test_unapproved_input_never_builds_or_reports(self):
        path = self.work / "record"
        status = dict(context=gate.context(self.pr, "review"), id=1, owner=1, state="success",
                      description=gate.review_stamp(local.REPO, self.pr, self.scope))
        for change in (None, dict(state="failure"), dict(state="pending"), dict(owner=2),
                       dict(description=gate.review_stamp(local.REPO, self.pr, dict(self.scope, files=["other"])))):
            self.status = [] if change is None else [dict(status, **change)]
            previous = self.status.copy()
            with self.subTest(change=change), patch.object(local, "exercise") as build, \
                    self.assertRaisesRegex(ValueError, "scope review"):
                self.command("run", "--vm", "guest", "--record", str(path))
            build.assert_not_called()
            self.assertEqual(self.status, previous)
            self.assertFalse(path.exists())

    def test_a_different_file_at_the_reserved_path_survives_failure(self):
        self.post(self.pr, self.head, "review", "success", gate.review_stamp(local.REPO, self.pr, self.scope))
        path = self.work / "record"

        def replace(*args):
            path.unlink()
            path.write_text("different file")
            raise OSError("interrupted")

        with patch.object(local, "exercise", side_effect=replace), self.assertRaisesRegex(OSError, "interrupted"):
            self.command("run", "--vm", "guest", "--record", str(path))
        self.assertEqual(path.read_text(), "different file")
        self.assertEqual(self.status[0]["state"], "failure")

    def test_lost_success_response_does_not_revoke_completed_stage(self):
        self.post(self.pr, self.head, "review", "success", gate.review_stamp(local.REPO, self.pr, self.scope))
        post = self.post

        def disconnect(*args):
            num = post(*args)
            if args[3] == "success":
                raise OSError("lost response")
            return num

        self.post = disconnect
        path = self.work / "record"
        record = dict(head=self.head, attempt=2, results={"folders": dict(artifact="1" * 64, mac=["add"], vm=["add"])})
        with patch.object(local, "exercise", return_value=record):
            self.command("run", "--vm", "guest", "--record", str(path))
        self.assertEqual([s["state"] for s in self.status], ["success", "pending", "success"])
        self.assertIn("verified", gate.verify(self.scope, local.REPO, self.pr, 1, self.status, path.read_text()))

    def test_unreachable_status_api_keeps_local_results_without_certifying_them(self):
        self.post(self.pr, self.head, "review", "success", gate.review_stamp(local.REPO, self.pr, self.scope))
        post = self.post

        def offline(*args):
            if args[3] == "success":
                self.unreachable = True
                raise OSError("disconnected")
            return post(*args)

        self.post = offline
        path = self.work / "record"
        record = dict(head=self.head, attempt=2, results={"folders": dict(artifact="1" * 64, mac=["add"], vm=["add"])})
        with patch.object(local, "exercise", return_value=record), self.assertRaises(local.UnconfirmedPublication):
            self.command("run", "--vm", "guest", "--record", str(path))
        self.assertEqual(self.status[0]["state"], "pending")
        self.assertEqual(path.read_text(), gate.PREFIX + gate.json_text(record) + " -->\n")
        with self.assertRaisesRegex(ValueError, "Unconfirmed"):
            gate.verify(self.scope, local.REPO, self.pr, 1, self.status, path.read_text())


class PairedProbes(unittest.TestCase):
    """Substitute just the platform commands, including their failure exits."""

    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.work = Path(temp.name)
        self.folder = self.work / "products"
        self.folder.mkdir()
        self.binary = self.folder / "Acceptance"
        self.binary.write_bytes(b"fixture")
        self.calls = []
        self.fail = ""
        self.guest = "/private/tmp/DuoProbe.12345678"
        self.vm_flag = "1"
        self.real_run = subprocess.run

    def step(self, stage):
        self.calls.append(stage)
        if stage == self.fail:
            raise subprocess.CalledProcessError(1, stage)

    def platform(self, command, **kwargs):
        self.assertTrue(kwargs["check"])
        if command[0] == "codesign":
            self.assertTrue(Path(command[-1]).exists())
            self.step("signature")
        elif str(command[0]).endswith("verify-signature.sh"):
            self.step("team")
        elif command[0] == "ditto":
            src, dest = command[-2:]
            if "-c" in command:
                with zipfile.ZipFile(dest, "w") as archive:
                    archive.write(src / "Acceptance", "Acceptance")
            else:
                with zipfile.ZipFile(src) as archive:
                    archive.extractall(dest)
        elif command[2] == "cp":
            self.assertEqual(command[-1], "guest:" + self.guest + "/probe.zip")
            self.archive = hashlib.sha256(command[-2].read_bytes()).hexdigest()
            self.step("copy")
        else:
            self.assertEqual(command[-1], "rm -rf -- " + self.guest)
            self.step("cleanup")

    def execute(self, *command, **kwargs):
        if len(command) == 1:
            self.assertEqual(command[0].read_bytes(), self.binary.read_bytes())
            self.step("mac")
            return "CASE host"
        self.assertEqual(command[2:4], ("exec", "guest"))
        script = command[-1]
        if "mktemp" in script:
            # Exercise the actual guest identity test with a controlled sysctl.
            prelude = ('sysctl() { test "$2" = kern.hv_vmm_present && echo ' + self.vm_flag + '; }\n'
                       'mktemp() { echo ' + self.guest + '; }\n')
            return self.real_run(["/bin/bash", "-euo", "pipefail", "-c", prelude + script],
                                 capture_output=True, text=True, check=True).stdout.strip()
        self.assertIn(self.archive, script)
        self.assertLess(script.index("shasum"), script.index("codesign"))
        self.assertLess(script.index("codesign"), script.index("exec ./Acceptance"))
        self.assertIn("-euo", command)
        self.step("vm")
        return "CASE guest"

    def pair(self):
        with patch.object(subprocess, "run", side_effect=self.platform), patch.object(local, "output", self.execute):
            return local.run_pair(self.folder, "guest", self.work)

    def test_two_verified_copies_and_distinct_observations(self):
        self.assertEqual(self.pair(), dict(artifact=self.archive, mac=["host"], vm=["guest"]))
        self.assertEqual(self.calls, ["signature", "team", "signature", "team", "mac", "copy", "vm", "cleanup"])

    def test_wrong_guest_identity_stops_before_transfer(self):
        self.vm_flag = "0"
        with self.assertRaises(subprocess.CalledProcessError):
            self.pair()
        self.assertNotIn("copy", self.calls)
        self.assertNotIn("vm", self.calls)

    def test_failed_commands_and_cleanup_prevent_results(self):
        for failure in ("signature", "team", "mac", "copy", "vm", "cleanup"):
            self.fail = failure
            self.calls.clear()
            with self.subTest(failure=failure):
                with self.assertRaises(subprocess.CalledProcessError):
                    self.pair()
                if failure in ("copy", "vm", "cleanup"):
                    self.assertEqual(self.calls[-1], "cleanup")
                else:
                    self.assertNotIn("copy", self.calls)

    def test_app_executable_cannot_escape_its_bundle(self):
        self.binary.unlink()
        contents = self.folder / "Acceptance.app/Contents"
        binary = contents / "MacOS/Probe"
        binary.parent.mkdir(parents=True)
        (contents / "Info.plist").write_bytes(plistlib.dumps({"CFBundleExecutable": "Probe"}))
        binary.symlink_to(Path(__file__).resolve())
        with self.assertRaisesRegex(ValueError, "executable"):
            local.verify_artifact(self.folder)
        binary.unlink()
        binary.write_bytes(b"fixture")
        with patch.object(subprocess, "run", side_effect=self.platform):
            self.assertEqual(local.verify_artifact(self.folder),
                             ("Acceptance.app", "Acceptance.app/Contents/MacOS/Probe"))


if __name__ == "__main__":
    unittest.main()
