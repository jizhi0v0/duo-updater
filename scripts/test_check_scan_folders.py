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
    def test_canonical_tmp_paths_cannot_hide_a_stale_or_duplicate_tool(self):
        guest = supervisor()["Guest"]("test", 0)
        guest.root, guest.version, guest.env = "/tmp/fixture", "891.2.3", ""
        guest.folder = guest.root + "/Trial/My Tools"
        default = guest.root + "/Trial/Control/leaf"
        custom = guest.folder + "/leaf"

        def inventory(*paths):
            guest.shell = lambda _: "\n".join(json.dumps(
                {"path": path, "tool": "leaf", "installedVersion": guest.version}) for path in paths)

        inventory("/private" + default, custom)
        guest.cli(True)
        inventory(default, "/private" + custom)
        with self.assertRaisesRegex(RuntimeError, "wrong set"):
            guest.cli(False)
        inventory(default, custom, "/private" + custom)
        with self.assertRaisesRegex(RuntimeError, "wrong set"):
            guest.cli(True)

    def test_queued_and_transient_focus_cannot_supply_a_folder_refresh(self):
        # Substitute the log source only. Exercise the same event reduction
        # on Linux and macOS without reading anyone's system log.
        script = MAPPING.with_name("refresh.sh").read_text()
        fixture = "events_for_test() { cat; }\nsleep() { exit 17; }\n"
        script = fixture + script.replace("/usr/bin/log show", "events_for_test")

        def run(lines, before="", stamp="2026-12-19 02:34:00.012"):
            log = "".join(stamp + " refresh[cli-tools] " + line + "\n" for line in lines)
            return subprocess.run(["bash", "-c", script, "refresh", "123", before],
                                  input=log, text=True, capture_output=True, timeout=3)

        queued = ["workbench focus → joins the pass in flight", "pass done in 2s (for workbench open)"]
        self.assertNotEqual(run(queued).returncode, 0)
        merged = ["workbench focus → run: local scan changed", "workbench focus → skip: checked"]
        self.assertNotEqual(run(merged).returncode, 0)
        self.assertEqual(run(merged + ["pass done in 1s (for workbench focus)"]).returncode, 0)
        for kind in ("focus", "open"):
            waiting = [merged[0], f"workbench {kind} → joins the pass in flight",
                       "pass done in 1s (for workbench focus)"]
            self.assertNotEqual(run(waiting).returncode, 0)
            self.assertEqual(run(waiting + [f"workbench {kind} → skip: checked"]).returncode, 0)
            self.assertNotEqual(run(waiting + ["pass still running after 30s (for workbench focus)",
                                               f"workbench {kind} → skip: checked"]).returncode, 0)
        settled = queued + ["workbench focus → skip: the scan agrees with the last check"]
        ready = run(settled)
        self.assertEqual(ready.returncode, 0)
        baseline = ready.stdout.strip()
        self.assertTrue(baseline)
        edit = ["after scan folders changed → run: local scan changed"]
        self.assertEqual(run(settled + edit, baseline).returncode, 0)
        self.assertNotEqual(run(settled + edit, baseline, "2026-12-19 02:40:00.000").returncode, 0)
        for wrong in ([], queued, queued + edit, edit + queued, ["after scan folders changed → skip: no report"],
                      ["after scan folders changed → joins the pass in flight"]):
            self.assertNotEqual(run(settled + wrong, baseline).returncode, 0)

    def test_busy_vm_refusal_retries_but_a_guest_error_does_not(self):
        guest = supervisor()["Guest"]("test", 0)
        busy = subprocess.CalledProcessError(125, [], stderr="vmpal: Two CLI commands are already running in this VM.")
        ran = subprocess.CalledProcessError(125, [], stderr="command failed")
        with patch("time.sleep"), patch.object(subprocess, "check_output", side_effect=[busy, "ok", ran]) as call:
            self.assertEqual(guest.shell("fixture"), "ok")
            with self.assertRaises(subprocess.CalledProcessError):
                guest.shell("fixture")
        self.assertEqual(call.call_count, 3)

    def test_missing_version_requires_a_matching_crop_and_stable_owned_row(self):
        guest = supervisor()["Guest"]("test", 0)
        guest.version = "891.62562378.3"
        guest.sidebar_right = 213
        path = {"text": "…/My 256237/leaf", "x": 103, "y": 220, "width": 142}
        captures = []

        def capture(command, **kwargs):
            file = Path(command[command.index("-o") + 1])
            self.assertIn("--region", command)
            file.write_bytes(b"fixture")
            captures.append(file)

        with patch.object(subprocess, "run", side_effect=capture), \
                patch.object(subprocess, "check_output", side_effect=["true", "false", "true", "true"]) as read:
            for visible, expected in [([path], True), ([path], False), ([], False), ([dict(path, y=249)], False)]:
                guest.sidebar = lambda: visible
                self.assertEqual(guest.read_row(path, "My 256237"), expected)
                self.assertEqual(read.call_args.args[0][-2:], ["My 256237/leaf", guest.version])
                self.assertFalse(captures[-1].exists())

    def test_combined_toolbar_keeps_the_cli_count_separate_from_restore(self):
        guest = supervisor()["Guest"]("test", 0)
        frame = {"screen": {"width": 1280}, "text": [
            {"text": "CLI 4 Restore o", "x": 144, "y": 80, "width": 96},
            {"text": "CLI 1 Restore 2", "x": 144, "y": 80, "width": 96},
            {"text": "CLI Restore 1", "x": 144, "y": 80, "width": 96}]}
        with patch.object(subprocess, "check_output", return_value=json.dumps(frame)):
            words = guest.words()
        self.assertEqual([w["text"] for w in words],
                         ["CLI 4", "Restore", "CLI 1", "Restore", "CLI Restore 1"])
        self.assertLess(words[0]["x"], 120)
        self.assertGreater(words[1]["x"], 150)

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

    def test_badge_cannot_follow_a_query_or_a_result_change(self):
        guest = supervisor()["Guest"]("test", 0)
        guest.search_box, guest.cli_button = (50, 118), (80, 89)
        guest.version, guest.custom_name = "891.12345678.3", "My 23567"

        def word(text, y):
            return {"text": text, "x": 80, "y": y}

        def frame(query, *folders):
            result = [word("CLI", 89), word("Q " + query, 118)]
            for i, folder in enumerate(folders):
                y = 180 + 100 * i
                result.extend([word("Leaf", y), word("…/" + folder + "/leaf", y + 24),
                               word(guest.version, y + 36)])
            return result

        query = guest.custom_name
        control = frame("Trial/Control", "Control")
        single = frame(query, query)
        extra = frame(query, query, "Control")
        for first, last, expected in [
            (single, single, True),
            (control, extra, False),
            (control, single, False),
            (frame(query, "Control"), single, False),
            (single, extra, False),
            (extra, extra, False),
        ]:
            observed = []
            with patch.object(guest, "sidebar", side_effect=[first, last]), \
                    patch.object(guest, "read_badge", return_value=True), \
                    patch.dict(guest.result.__globals__, wait_for=lambda _, check, seconds: observed.append(check())):
                guest.result(query, query)
            self.assertEqual(observed, [expected], (first, last))

    def test_missing_cli_count_requires_a_stable_badge_and_the_current_query(self):
        guest = supervisor()["Guest"]("test", 0)
        guest.search_box, guest.cli_button = (50, 118), (80, 89)
        guest.version, guest.custom_name = "891.12345678.3", "My Tools"
        label = {"text": "CLI", "x": 80, "y": 89}
        query = {"text": "Trial/", "x": 50, "y": 118}
        rows = [{"text": text, "x": 85, "y": y} for text, y in
                [("Leaf", 188), ("…/Control/leaf", 215), (guest.version, 227)]]
        first = [label, query, *rows]
        for confirmed, current, expected in [
            (True, first, True),
            (False, first, False),
            (True, [*first, dict(label, text="2", y=75)], False),
            (True, [dict(label, x=86), query, *rows], False),
            (True, [label, dict(query, text="Trial/Control"), *rows], False),
            (True, [label, query], False),
        ]:
            observed = []
            with patch.object(guest, "sidebar", side_effect=[first, current]), \
                    patch.object(guest, "read_badge", return_value=confirmed) as read, \
                    patch.dict(guest.result.__globals__, wait_for=lambda _, check, seconds: observed.append(check())):
                guest.result("Trial/", "Control", custom=False)
            self.assertEqual(observed, [expected], current)
            read.assert_called_once_with(label, "1")

    def test_explicit_and_ambiguous_tab_counts_never_use_the_crop(self):
        guest = supervisor()["Guest"]("test", 0)
        guest.cli_button = (80, 89)
        for labels, count, matches in [
            (["CLI 1"], "1", True), (["CLI", "2"], "2", True),
            (["CLI", "2"], "1", False), (["CLI", "0"], "1", False),
            (["CLI", "1", "2"], "1", False), (["CLI", "CLI"], "1", False),
            (["Restore"], "1", False),
        ]:
            words = [{"text": t, "x": 80, "y": 89} for t in labels]
            with patch.object(guest, "sidebar", return_value=words), patch.object(guest, "read_badge") as read:
                self.assertEqual(bool(guest.counted_sidebar(count)), matches, labels)
                read.assert_not_called()

    def test_native_badge_requires_the_whole_region_in_the_active_workbench(self):
        guest = supervisor()["Guest"]("test", 0)
        guest.workbench_id = 41
        label = {"text": "CLI", "x": 80, "y": 89}
        workbench = dict(id=41, owned=True, box=dict(X=0, Y=20, Width=500, Height=430))
        panel = dict(id=42, owned=False, box=dict(X=100, Y=63, Width=100, Height=12))
        for active, windows in [(False, [workbench]), (True, [panel, workbench]),
                                (True, [dict(panel, owned=True), workbench]), (True, [])]:
            with patch.object(guest, "windows", return_value=(active, 1280, windows)), \
                    patch.object(subprocess, "run") as capture:
                self.assertFalse(guest.read_badge(label, "1"))
                capture.assert_not_called()
        for value, expected in [("1\n", True), ("2\n", False), ("11", False), ("", False)]:
            with patch.object(guest, "windows", return_value=(True, 1280, [workbench, panel])), \
                    patch.object(subprocess, "run"), patch.object(subprocess, "check_output", return_value=value):
                self.assertEqual(guest.read_badge(label, "1"), expected)

    def test_misread_filename_requires_an_independent_path_and_version_match(self):
        guest = supervisor()["Guest"]("test", 0)
        guest.version = "891.12345678.3"
        guest.search_box, guest.cli_button = (50, 118), (80, 89)
        path = {"text": "…/My 75983/leat", "x": 105, "y": 220, "width": 144}
        for label, confirmed, expected in [(guest.version, False, False), (guest.version, True, True),
                                           ("", True, True), ("891.2.3", True, False)]:
            labels = [("Q My 75983", 118), ("Leaf", 188), (label, 232), ("1", 78)]
            guest.sidebar = lambda: [path] + [{"text": t, "x": 85, "y": y} for t, y in labels]
            observed = []
            with patch.dict(guest.result.__globals__, wait_for=lambda _, check, seconds: observed.append(check())), \
                    patch.object(guest, "read_row", return_value=confirmed) as read:
                guest.result("My 75983", "My 75983")
            self.assertEqual(observed, [expected])
            if label and label != guest.version:
                read.assert_not_called()
            else:
                read.assert_called_once_with(path, "My 75983")

    def test_filtering_out_the_custom_row_cannot_certify_removal(self):
        guest = runpy.run_path(str(Path(__file__).parent / "scan-folders/vm.py"))["Guest"]("test", 0)
        guest.custom_name = "My Tools"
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

    def test_refocusing_workbench_cannot_certify_a_live_refresh(self):
        guest = supervisor()["Guest"]("test", 0)
        guest.settings_id, guest.workbench_id = 12, 14
        guest.sidebar = lambda: [{"text": "Trial/", "x": 50, "y": 118},
                                 {"text": 'No Results for "Trial/"', "x": 50, "y": 180}]
        guest.search_box = (50, 118)

        def windows(*ids):
            return True, 2560, [{"id": i, "owned": True, "layer": 0} for i in ids]

        front = windows(12, 14)
        for changed in (windows(14), windows(14, 12)):
            with patch.object(guest, "windows", side_effect=[front, changed]):
                with self.assertRaisesRegex(RuntimeError, "Settings lost focus"):
                    guest.result("Trial/", None, behind_settings=True)
        guest.windows = lambda: front
        guest.result("Trial/", None, behind_settings=True)

    def test_picker_requires_this_attempt_in_the_location_popup(self):
        guest = supervisor()["Guest"]("test", 0)
        guest.custom_name = "My 12345678"
        clicks = []
        guest.active = lambda: None
        guest.act = lambda xy, wait: clicks.append(xy)

        def once(description, check):
            result = check()
            if not result:
                raise RuntimeError(description)
            return result

        with patch.dict(guest.confirm_picker.__globals__, wait_for=once):
            for name, y in [("My Tools", 70), (guest.custom_name, 135), (guest.custom_name, 70)]:
                guest.visible = lambda window: [
                    {"text": "Choose a folder containing apps or command-line tools.", "x": 200, "y": 50},
                    {"text": name, "x": 250, "y": y}, {"text": "Add", "x": 400, "y": 250}]
                if name != guest.custom_name or y == 135:
                    with self.assertRaisesRegex(RuntimeError, "selected VM fixture"):
                        guest.confirm_picker()
                else:
                    guest.confirm_picker()
        self.assertEqual(clicks, [(400, 250)])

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
        guest.workbench_id = 12
        guest.windows = lambda: (True, 2560, [{"owned": True, "layer": 0, "id": i} for i in (14, 12)])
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
    def test_termination_during_vm_cleanup_cannot_sign(self):
        exercise = self.accept.__globals__["exercise"]
        args = SimpleNamespace(pr=PR, vm="guest", menu_x=0, negative_control=False)
        events = []

        def run_guest(*args):
            signal.raise_signal(signal.SIGTERM)
            events.append("guest cleanup")
            return CASES

        guest = SimpleNamespace(run=run_guest)
        with patch.dict(exercise.__globals__, build=lambda *a: None, hashes=lambda *a: ("a", "b"),
                        run_mac=lambda *a: CASES, Guest=lambda *a: guest,
                        receipts=lambda *a: events.append("receipts"),
                        subprocess=SimpleNamespace(run=lambda *a, **kw: None)), \
                patch.object(gate, "plan", return_value=(None, CASES)), \
                redirect_stdout(io.StringIO()):
            with self.assertRaises(KeyboardInterrupt):
                exercise(args, Path(), HEAD, "a" * 32, lambda: None, None)
        self.assertEqual(events, ["guest cleanup"])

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
