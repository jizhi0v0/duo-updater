#!/usr/bin/env python3
"""Real signatures and simulated PR responses for the scan-folder gate."""

import base64
from contextlib import redirect_stdout
import io
import json
from pathlib import Path
import runpy
import signal
import subprocess
import sys
import tempfile
from types import SimpleNamespace
import unittest
from unittest.mock import patch

import check_scan_folders as gate

HEAD = "1" * 40
REPO = "example/updater"
PR = 17
PICKER = "App/Sources/Settings/FoldersSettingsPage.swift"
DISCOVERY = "DuoUpdaterCore/Sources/DuoUpdaterCore/CLITools/CLIScanFolders.swift"
MAPPING = Path(__file__).parent / "scan-folders/TEST_MAPPING"
CASES = json.loads(MAPPING.read_text())["presubmit"]


def supervisor():
    directory = MAPPING.parent
    with patch.object(sys, "path", [str(directory), *sys.path]):
        return runpy.run_path(str(directory / "run.py"))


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
        cls.public = base64.b64encode(der).decode("ascii")

    def receipt(self, lane, case, sha=HEAD, run="a" * 32, app="b" * 64, cli="c" * 64, result="pass"):
        payload = f"{lane} {sha} {run} {app} {cli} {case} {result}"
        with tempfile.TemporaryDirectory() as directory:
            message = Path(directory) / "input"
            message.write_text(f"duo-scan-folders-v2 {REPO} {PR} {payload}")
            sig = subprocess.check_output([
                "openssl", "dgst", "-sha256", "-sign", "/dev/stdin", str(message),
            ], input=self.key)
        return f"<!-- duo-scan-folders-v2 {payload} {sig.hex()} -->\n"

    def lane(self, lane, skip=(), **kwargs):
        return "".join(self.receipt(lane, case, **kwargs) for case in CASES if case not in skip)

    def statuses(self, key=None, owner=1, run="a" * 32):
        author = {"creator": {"id": owner}, "context": f"duo/scan-folders/pr-{PR}"}
        return [dict(author, state="success", description=f"Passed Mac + VM attempt {int(run, 16)}"),
                dict(author, state="pending", id=int(run, 16),
                     description="Mac + VM " + (self.public if key is None else key))]

    def allows(self, body, repo=REPO, pr=PR, key=None, statuses=None):
        records = self.statuses(key) if statuses is None else statuses
        return gate.evaluate(repo, pr, HEAD, body, 1, lambda: records, set(CASES))[0]

    def test_two_current_results_required_even_with_prose(self):
        mac, vm = self.lane("mac"), self.lane("vm")
        self.assertTrue(self.allows(PROSE + vm + mac))
        self.assertIn("vm:", gate.evaluate(REPO, PR, HEAD, mac, 1, self.statuses, set(CASES))[1])
        for invalid in ("", mac, vm, mac + mac, mac + vm + vm, mac + self.lane("vm", result="fail"),
                        mac + self.lane("vm", sha="2" * 40), mac + vm[:-6], mac + vm.replace("vm", "other")):
            self.assertFalse(self.allows(PROSE + invalid))

    def test_ci_names_missing_cases_per_machine_even_after_the_supervisor_passed(self):
        # The union contains every case. Neither machine has actually covered them all.
        body = PROSE + self.lane("mac", {"window-reopen", "exclude-nested"}) + self.lane(
            "vm", {"cli-discovery", "exclude-unrelated"})
        passed, reason = gate.evaluate(REPO, PR, HEAD, body, 1, self.statuses, set(CASES))
        self.assertFalse(passed)
        self.assertIn("mac: exclude-nested, window-reopen", reason)
        self.assertIn("vm: cli-discovery, exclude-unrelated", reason)

    def test_case_name_is_signed_and_an_extra_case_cannot_replace_a_missing_one(self):
        partial = self.lane("vm") + self.lane("mac", {"live-removal"})
        duplicate = self.receipt("mac", "cli-removal")
        self.assertFalse(self.allows(partial + duplicate))
        self.assertFalse(self.allows(partial + self.receipt("mac", "imaginary")))
        self.assertFalse(self.allows(partial + duplicate.replace("cli-removal", "live-removal")))
        valid = partial + self.receipt("mac", "live-removal")
        self.assertTrue(self.allows(valid))
        self.assertFalse(self.allows(valid.replace("folders-v2", "folders-v1")))
        self.assertFalse(gate.evaluate(REPO, PR, HEAD, valid, 1, self.statuses, set(CASES) | {"more"})[0])

    def test_invalid_or_weakened_mapping_is_rejected(self):
        current = json.loads(MAPPING.read_text())
        with tempfile.TemporaryDirectory() as tmp:
            candidate = Path(tmp, "TEST_MAPPING")
            for changed in ({}, dict(current, paths=[]), dict(current, paths=[PICKER]),
                            dict(current, presubmit=CASES[:-1]), dict(current, presubmit=[]),
                            dict(current, presubmit=CASES + [CASES[0]]), dict(current, presubmit=CASES + ["skip all"])):
                candidate.write_text(json.dumps(changed))
                with self.assertRaises(ValueError):
                    gate.plan(candidate)
            candidate.write_text(json.dumps(dict(current, presubmit=CASES + ["extra-recheck"])))
            self.assertIn("extra-recheck", gate.plan(candidate)[1])

    def test_exit_zero_does_not_sign_an_omitted_assertion(self):
        # Exercise the real stdout parser, supervisor, signer and verifier.
        # Only the build, guest and Mac driver are fixtures.
        args = SimpleNamespace(pr=PR, vm="guest", menu_x=0, negative_control=False)
        exercise = supervisor()["exercise"]
        guest = SimpleNamespace(run=lambda *a: CASES)
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            location = root / "source/scripts/scan-folders"
            location.mkdir(parents=True)
            (location / MAPPING.name).write_bytes(MAPPING.read_bytes())
            for skip in ({"window-reopen"}, set()):
                transcript = "PASS scan folders\n" + "".join(f"CASE {s}\n" for s in CASES if s not in skip)
                process = SimpleNamespace(run=lambda *a, **kw: subprocess.CompletedProcess([], 0, transcript),
                                          check_output=subprocess.check_output, PIPE=subprocess.PIPE)
                stream = io.StringIO()
                with patch.dict(exercise.__globals__, build=lambda *a: directory, Guest=lambda *a: guest,
                                hashes=lambda _: ("b" * 64, "c" * 64), subprocess=process, REPO=REPO), \
                        redirect_stdout(stream):
                    if skip:
                        with self.assertRaisesRegex(SystemExit, "mac: window-reopen"):
                            exercise(args, root, HEAD, "a" * 32, lambda: None, self.key)
                    else:
                        exercise(args, root, HEAD, "a" * 32, lambda: None, self.key)
                self.assertEqual(self.allows(stream.getvalue()), not skip)

    def test_cannot_reuse_or_edit_receipts(self):
        both = self.lane("mac") + self.lane("vm")
        self.assertFalse(self.allows(both, repo="another/updater"))
        self.assertFalse(self.allows(both, pr=PR + 1))
        self.assertFalse(self.allows(both, key=""))
        self.assertFalse(self.allows(both, key="d" * 122 + "=="))
        self.assertFalse(self.allows(both.replace("c" * 64, "d" * 64)))
        failed = self.lane("vm", result="fail")
        self.assertFalse(self.allows(self.lane("mac") + failed.replace("fail", "pass")))
        for mismatch in (dict(app="0" * 64), dict(cli="0" * 64), dict(run="0" * 32)):
            self.assertFalse(self.allows(self.lane("mac") + self.lane("vm", **mismatch)))

    def test_new_attempt_revokes_previous_success(self):
        body = self.lane("mac") + self.lane("vm")
        previous = self.statuses()
        done, start = self.statuses(run="b" * 32)
        for latest in ([start], [dict(done, state="failure"), start], [done, start],
                       self.statuses(owner=2), [previous[0], start]):
            self.assertFalse(self.allows(body, statuses=latest + previous))
        self.assertFalse(self.allows(body, statuses=[]))
        self.assertTrue(self.allows(body, statuses=[{"context": "another job"}] + previous))

    def test_scope_and_incomplete_files(self):
        def check(name, old=None, count=1, head=HEAD, after=HEAD, body=PROSE, returned=1):
            data = {"body": body, "head": {"sha": head, "ref": "release/example"}, "changed_files": count,
                    "base": {"repo": {"owner": {"id": 1}}}}
            records = "\n".join(json.dumps(s) for s in self.statuses())
            files = "\n".join(json.dumps([name, old]) for _ in range(returned))
            with patch.object(gate, "gh", side_effect=[json.dumps(data), files, after, records]):
                return gate.check(REPO, PR, HEAD)[0]

        self.assertTrue(check("docs/two words.md"))
        self.assertTrue(check(PICKER, body=self.lane("mac") + self.lane("vm")))
        self.assertFalse(check(PICKER))
        self.assertFalse(check(DISCOVERY))
        self.assertFalse(check("docs/new name", old=DISCOVERY))
        self.assertFalse(check("scripts/scan-folders/main.swift"))
        self.assertFalse(check("scripts/scan-folders/TEST_MAPPING"))
        self.assertFalse(check("scripts/test_check_scan_folders.py"))
        self.assertFalse(check(".github/workflows/real-machine.yml"))
        self.assertTrue(check("README.md", count=3000, returned=3000))
        self.assertFalse(check("README.md", count=3001, returned=3000))
        self.assertFalse(check("README.md", head="0" * 40))
        self.assertFalse(check("README.md", after="0" * 40))


class WorkbenchObservationTests(unittest.TestCase):
    def test_live_custom_result_rejects_duplicates_and_stale_versions(self):
        guest = runpy.run_path(str(Path(__file__).parent / "scan-folders/vm.py"))["Guest"]("test", 0)
        guest.version = "891.12345678.3"
        guest.search_box, guest.cli_button = (50, 118), (80, 89)

        def matches(count, version):
            visible = [("Trial/My Tools", 118), ("Leaf", 188), ("…/My Tools/leaf", 215),
                       (version, 227), (count, 78)]
            guest.sidebar = lambda: [{"text": text, "x": 85, "y": y} for text, y in visible]
            observed = []
            with patch.dict(guest.result.__globals__, wait_for=lambda _, check, seconds: observed.append(check())):
                guest.result("Trial/My Tools", "My Tools")
            return observed

        self.assertEqual(matches("1", guest.version), [True])
        self.assertEqual(matches("2", guest.version), [False])
        self.assertEqual(matches("1", "891.2.3"), [False])

    def test_filtering_out_the_custom_row_cannot_certify_removal(self):
        guest = runpy.run_path(str(Path(__file__).parent / "scan-folders/vm.py"))["Guest"]("test", 0)
        guest.version = "891.12345678.3"
        guest.search_box, guest.cli_button = (50, 118), (80, 89)
        for text, expected in (("Q Trial/", True), ("Trial/", True),
                               ("Q Trial/Control", False), ("otherTrial/", False)):
            words = [(text, 118), ("Leaf", 188), ("…/Control/leaf", 215), (guest.version, 227), ("1", 78)]
            guest.sidebar = lambda: [{"text": t, "x": 85, "y": y} for t, y in words]
            observed = []
            with patch.dict(guest.result.__globals__, wait_for=lambda _, check, seconds: observed.append(check())):
                guest.result("Trial/", "Control", custom=False)
            self.assertEqual(observed, [expected], text)

    def test_dead_client_does_not_skip_guest_shutdown(self):
        guest = runpy.run_path(str(Path(__file__).parent / "scan-folders/vm.py"))["Guest"]("test", 0)
        guest.root, guest.executable = "/tmp/fixture", "/tmp/fixture/TestApp"
        guest.process = SimpleNamespace(poll=lambda: 1, wait=lambda timeout: 1)
        commands = []
        guest.shell = commands.append
        with self.assertRaisesRegex(RuntimeError, "client exited"):
            guest.stop()
        self.assertIsNone(guest.process)
        self.assertIn(".terminate", commands[0])
        self.assertIn("is_test_app", commands[-1])
        self.assertTrue(all(guest.executable in command for command in commands))

    def test_removal_requires_the_fixture_and_its_own_button(self):
        guest = runpy.run_path(str(Path(__file__).parent / "scan-folders/vm.py"))["Guest"]("test", 0)
        guest.folder, guest.settings_id = "/tmp/fixture", 14
        label = {"text": guest.folder, "x": 400, "y": 381}
        button = {"text": "Remove", "x": 550, "y": 375}
        clicks = []
        guest.act = lambda xy, wait: clicks.append(xy)
        for paths, words in ((["other"], [label, button]), ([guest.folder], [button]),
                             ([guest.folder], [label, dict(button, y=410)]),
                             ([guest.folder], [label, button, dict(button, y=410)])):
            guest.paths = lambda: paths
            guest.visible = lambda window: words
            with self.assertRaises(RuntimeError):
                guest.remove_fixture()
        self.assertEqual(clicks, [])
        guest.visible = lambda window: [label, button] if window == 14 else []
        guest.remove_fixture()
        self.assertEqual(clicks, [(550, 375)])

    def test_only_visible_text_in_the_launched_workbench_sidebar(self):
        guest = runpy.run_path(str(Path(__file__).parent / "scan-folders/vm.py"))["Guest"]("test", 0)
        guest.workbench_id = 12
        guest.sidebar_right = 400

        def window(number, owned, x, y, width, height):
            return {"id": number, "owned": owned,
                    "box": {"X": x, "Y": y, "Width": width, "Height": height}}

        # Coordinates returned by OCR are at half the guest's logical width.
        windows = [window(10, False, 200, 200, 160, 80),  # another instance
                   window(11, True, 400, 200, 160, 80),   # Settings
                   window(12, True, 160, 180, 1800, 800)]
        guest.words = lambda: [{"text": "Leaf", "x": x, "y": 120} for x in (45, 125, 240, 310, 600)]
        guest.windows = lambda: (True, 2560, windows)
        self.assertEqual([w["x"] for w in guest.sidebar()], [310])
        guest.windows = lambda: (False, 2560, windows)
        with self.assertRaisesRegex(RuntimeError, "focus"):
            guest.sidebar()


class SupervisorTests(unittest.TestCase):
    def test_interrupt_waits_for_cleanup_and_cannot_sign(self):
        run_mac = self.accept.__globals__["run_mac"]
        cleaned = []
        prior = signal.getsignal(signal.SIGINT)

        def driver(command, *, start_new_session, **kwargs):
            self.assertTrue(start_new_session)
            signal.raise_signal(signal.SIGINT)
            cleaned.append(True)

        with patch.object(subprocess, "run", side_effect=driver):
            with self.assertRaises(KeyboardInterrupt):
                run_mac("fixture", "release")
        self.assertEqual(cleaned, [True])
        self.assertIs(signal.getsignal(signal.SIGINT), prior)

    def setUp(self):
        self.accept = supervisor()["accept"]
        self.gate = "Require signed Mac and VM results for scan folders"
        self.missing = "Missing scan-folder acceptance on mac, vm"
        self.preflight = ["0", HEAD, "", HEAD, "jizhi0v0", "81", json.dumps([10, "failure", [self.gate]]),
                          self.missing]

    def test_failed_checkout_is_not_a_gate_rejection(self):
        answers = iter([*self.preflight[:-2], '[10,"failure",["Check out"]]'])
        with patch.dict(self.accept.__globals__, output=lambda *args: next(answers)):
            with self.assertRaisesRegex(RuntimeError, "outside"):
                self.accept(SimpleNamespace(pr=PR), None)

    def test_verifier_error_is_not_a_gate_rejection(self):
        answers = iter([*self.preflight[:-1], ""])
        with patch.dict(self.accept.__globals__, output=lambda *args: next(answers)):
            with self.assertRaisesRegex(RuntimeError, "negative control"):
                self.accept(SimpleNamespace(pr=PR), None)

    def test_pr_edit_cannot_reopen_a_successful_or_active_attempt(self):
        for history in ("success\npending", "failure\nsuccess\npending", "pending\nfailure"):
            answers = iter([*self.preflight, history])
            with patch.dict(self.accept.__globals__, output=lambda *args: next(answers)):
                with self.assertRaisesRegex(RuntimeError, "new revision"):
                    self.accept(SimpleNamespace(pr=PR), None)

    def test_failure_revokes_before_build_and_never_publishes_success(self):
        events = []
        answers = iter([*self.preflight, "failure\npending", "", "81",
                        json.dumps([11, "failure", [self.gate]]), self.missing, HEAD])

        def output(*args):
            if args[:2] == ("gh", "api") and "/statuses/" in args[2]:
                events.extend(a for a in args if a.startswith("state="))
                return "42"
            return next(answers)

        def broken(*args):
            events.append("build")
            raise RuntimeError("Build failed")

        with patch.dict(self.accept.__globals__, output=output, build=broken):
            with self.assertRaisesRegex(RuntimeError, "Build failed"):
                self.accept(SimpleNamespace(pr=PR), None)
        self.assertEqual(events, ["state=pending", "build", "state=failure"])


if __name__ == "__main__":
    unittest.main()
