#!/usr/bin/env python3
"""Exercise the supervised commands without contacting GitHub or a signing machine."""

import argparse
import hashlib
import io
import json
import os
from pathlib import Path
import plistlib
import shutil
import subprocess
import tempfile
import unittest
from unittest.mock import Mock, patch
import zipfile

import acceptance as local
import acceptance_flow as flow
import check_acceptance_coverage as gate

DATED = "## Real-machine result (2026-12-19)\n- Both probes passed.\n"


class BuildStorage(unittest.TestCase):
    def test_custom_volume_must_already_exist_and_be_private(self):
        with tempfile.TemporaryDirectory() as folder, patch.dict(os.environ, DUO_ACCEPTANCE_BUILD_ROOT=""):
            self.assertIsNone(local.build_root())
            root = Path(folder) / "build"
            os.environ["DUO_ACCEPTANCE_BUILD_ROOT"] = str(root)
            with self.assertRaises(FileNotFoundError):
                local.build_root()
            root.mkdir(mode=0o700)
            self.assertEqual(local.build_root(), root)
            with patch.object(local.os, "getuid", return_value=root.stat().st_uid + 1):
                with self.assertRaises(ValueError):
                    local.build_root()
            os.environ["DUO_ACCEPTANCE_BUILD_ROOT"] = os.path.relpath(root)
            with self.assertRaises(ValueError):
                local.build_root()
            alias = Path(folder) / "alias"
            alias.symlink_to(root)
            os.environ["DUO_ACCEPTANCE_BUILD_ROOT"] = str(alias)
            with self.assertRaises(ValueError):
                local.build_root()
            os.environ["DUO_ACCEPTANCE_BUILD_ROOT"] = str(root)
            root.chmod(0o755)
            with self.assertRaises(ValueError):
                local.build_root()

    def test_cache_storage_and_fallback_preserve_release_arguments(self):
        driver = Path(__file__).with_name("acceptance-xcode.sh").resolve()
        command = r'''source "$1"
xcodebuild() {
    if [[ "$1" == -xcconfig ]]; then
        grep '^COMPILATION_CACHE_' "$2"
        shift 2
    fi
    printf '%s\n' "$@"
}
acceptance_xcodebuild "$PWD" "$PWD/dd" -configuration Release -derivedDataPath "$PWD/dd"
'''
        with tempfile.TemporaryDirectory(dir="/tmp") as tmp:
            root = Path(tmp).resolve()
            def invoke(**options):
                env = dict(HOME=str(root), PATH=os.defpath, DUO_ACCEPTANCE_BUILD_ROOT=str(root))
                env.update(options)
                return subprocess.check_output(["/bin/bash", "-eu", "-c", command, "test", driver],
                                               cwd=root, env=env, text=True).splitlines()

            plain = ["-configuration", "Release", "-derivedDataPath", str(root / "dd")]
            self.assertEqual(invoke(DUO_ACCEPTANCE_XCODE_CACHE="0"), plain)
            self.assertEqual(invoke(XCODE_XCCONFIG_FILE="custom"), plain)
            missing = root / "missing"
            for enabled in ("0", "1"):
                with self.assertRaises(subprocess.CalledProcessError):
                    invoke(DUO_ACCEPTANCE_BUILD_ROOT=str(missing), DUO_ACCEPTANCE_XCODE_CACHE=enabled)
                self.assertFalse(missing.exists())
            (root / "two words").mkdir(mode=0o700)
            self.assertEqual(invoke(DUO_ACCEPTANCE_BUILD_ROOT=str(root / "two words")), plain)
            cached = invoke()
            self.assertIn(f"COMPILATION_CACHE_CAS_PATH = {root}/acceptance-cas", cached)
            self.assertEqual(cached[-4:], plain)
            (root / "acceptance-cas").rmdir()
            cache = root / "acceptance-cas"
            cache.write_text("occupied")
            self.assertEqual(invoke(), plain)
            self.assertEqual(cache.read_text(), "occupied")
            cache.unlink()
            cache.symlink_to(root)
            self.assertEqual(invoke(), plain)

    def test_distinct_exports_map_to_one_compiler_cache(self):
        driver = Path(__file__).with_name("acceptance-xcode.sh").resolve()
        with tempfile.TemporaryDirectory(dir="/tmp") as tmp:
            root = Path(tmp).resolve()
            for name in ("first", "second"):
                export = root / name
                stage = export / (".stage-" + name)
                stage.mkdir(parents=True)
                dd = stage / "dd"
                env = dict(HOME=str(root), PATH=os.defpath, DUO_ACCEPTANCE_BUILD_ROOT=str(root))
                config = subprocess.check_output(["/bin/bash", "-eu", "-c", r'''source "$1"
xcodebuild() { test "$1" = -xcconfig && cat "$2"; }
acceptance_xcodebuild "$2" "$3" -derivedDataPath "$3" -configuration Release
''', "test", driver, stage, dd], cwd=export, env=env, text=True).splitlines()
                self.assertIn("COMPILATION_CACHE_ENABLE_CACHING = YES", config)
                self.assertIn(f"COMPILATION_CACHE_CAS_PATH = {root}/acceptance-cas", config)
                for language in ("SWIFT", "CLANG"):
                    for setting in ("ENABLE_PREFIX_MAPPING", "ENABLE_PROJECT_PREFIX_MAPPING"):
                        self.assertIn(f"{language}_{setting} = YES", config)
                    key = language + "_OTHER_PREFIX_MAPPINGS ="
                    maps = next(line[len(key):].split() for line in config if line.startswith(key))
                    physical = [m for m in maps if m.startswith(str(export))]
                    self.assertEqual(physical, [f"{dd}/SourcePackages=/^duo-packages",
                                                f"{stage}=/^duo-stage", f"{export}=/^duo-export"])

    @unittest.skipUnless(os.environ.get("DUO_TEST_XCODE_CACHE") == "1", "requires local Xcode")
    def test_xcode_replays_compilation_across_clean_exports(self):
        driver = Path(__file__).with_name("acceptance-xcode.sh").resolve()
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp).resolve()
            for name in ("cold", "warm", "off"):
                export = root / name
                stage = export / (".stage-" + name)
                (stage / "Sources").mkdir(parents=True)
                (stage / "Package.swift").write_text("""// swift-tools-version: 6.0
import PackageDescription
let package = Package(name: "CacheProbe", targets: [.executableTarget(name: "CacheProbe", path: "Sources")])
""")
                (stage / "Sources/main.swift").write_text('print("probe")')
                env = dict(os.environ, DUO_ACCEPTANCE_BUILD_ROOT=str(root),
                           DUO_ACCEPTANCE_XCODE_CACHE="0" if name == "off" else "1")
                env.pop("XCODE_XCCONFIG_FILE", None)
                log = subprocess.check_output(["/bin/bash", "-eu", "-c", r'''source "$1"
stage=$2
xcodebuild() { (cd "$stage"; command xcodebuild "$@"); }
acceptance_xcodebuild "$stage" "$stage/dd" -scheme CacheProbe -configuration Release \
    -destination platform=macOS,arch=arm64 -derivedDataPath "$stage/dd" \
    COMPILATION_CACHE_ENABLE_DIAGNOSTIC_REMARKS=YES CODE_SIGNING_ALLOWED=NO build
''', "test", driver, stage], cwd=export, env=env, text=True)
                self.assertEqual("replay cache hit" in log, name == "warm", name)
                binary = stage / "dd/Build/Products/Release/CacheProbe"
                self.assertEqual(subprocess.check_output([binary], text=True), "probe\n")

    @unittest.skipUnless(os.environ.get("DUO_TEST_SIGNED_CACHE") == "1", "requires Release signing")
    def test_signed_workbench_replay_across_exports(self):
        repo = Path(__file__).resolve().parents[1]
        revision = subprocess.check_output(["git", "rev-parse", "HEAD"], cwd=repo, text=True).strip()
        with tempfile.TemporaryDirectory(dir=local.build_root()) as folder:
            root = Path(folder).resolve()
            # Preserve the registered build and signing commands. Request the
            # compiler remarks and expose them even though probes use -quiet.
            wrapper = root / "xcodebuild"
            wrapper.write_text("""#!/bin/bash
set -eu
args=()
for arg in "$@"; do
    [[ "$arg" == -quiet ]] || args+=("$arg")
done
exec /usr/bin/xcodebuild "${args[@]}" COMPILATION_CACHE_ENABLE_DIAGNOSTIC_REMARKS=YES
""")
            wrapper.chmod(0o700)
            snapshot = root / "source.tar"
            subprocess.run(["git", "archive", "-o", snapshot, revision], cwd=repo, check=True)
            target = "(in target 'Acceptance' from project 'Acceptance')"
            for mode in ("cold", "warm", "off"):
                with self.subTest(mode=mode), tempfile.TemporaryDirectory(dir=root) as export:
                    source = Path(export)
                    out = source / "products"
                    out.mkdir()
                    subprocess.run(["tar", "-xf", snapshot, "-C", source], check=True)
                    env = dict(os.environ, DUO_ACCEPTANCE_BUILD_ROOT=str(root),
                               PATH=str(root) + os.pathsep + os.environ["PATH"],
                               DUO_ACCEPTANCE_XCODE_CACHE="0" if mode == "off" else "1")
                    env.pop("XCODE_XCCONFIG_FILE", None)
                    log = subprocess.check_output(
                        ["/bin/bash", "scripts/acceptance/brew-guidance/build.sh", out],
                        cwd=source, env=env, text=True)
                    subprocess.run(["codesign", "--verify", "--deep", "--strict", out / "Acceptance.app"],
                                   check=True)
                    # A hit in a package or a precompiled module is insufficient.
                    lines = log.splitlines()
                    builds = [i for i, line in enumerate(lines) if line.startswith("SwiftCompile ")
                              and "WorkbenchWindowView.swift" in line and line.endswith(target)]
                    self.assertEqual(len(builds), 1)
                    section = lines[builds[0] + 1:]
                    end = next((i for i, line in enumerate(section) if line.startswith("SwiftCompile ")),
                               len(section))
                    remarks = [line for line in section[:end]
                               if line.startswith("note: Replay cache ") and line.endswith(target)]
                    expected = {"cold": ["miss"], "warm": ["hit"], "off": []}
                    self.assertEqual(remarks, [f"note: Replay cache {state} {target}" for state in expected[mode]])


class Commands(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.work = Path(self.temp.name)
        state = patch.object(local, "REVIEW_STATE", self.work / "reviews")
        state.start()
        self.addCleanup(state.stop)
        self.pr = 4
        self.head = "c" * 40
        self.data = dict(state="open", title="Add folders", body="## Intent\r\nAdd a folder.\r\nKeep existing ones.",
                         base=dict(ref="main", sha="b" * 40, repo={"owner": {"id": 1}}), head={"sha": self.head})
        self.scope = dict(suites={"folders": ["add"]}, policy=[], files=[], **gate.revision(self.data))
        self.status = []
        self.raises = False
        self.unreachable = False
        self.authenticated = "1"
        self.dirty = ""
        self.render = lambda goal, *_, **__: goal + "\nDiff and assertions"

    def post(self, pr, head, stage, state, description):
        self.assertEqual((pr, head), (self.pr, self.head))
        if self.raises and state == "success":
            raise OSError("Could not post result")
        num = len(self.status) + 1
        self.status.insert(0, dict(context=gate.context(pr, stage), id=num,
                                   state=state, owner=1, description=description))
        return num

    def command(self, *args, on_print=None):
        def api(path, *opts):
            if path == "user":
                return self.authenticated
            self.assertTrue(path.endswith(f"/pulls/{self.pr}"))
            return json.dumps(self.data)

        def history(*args):
            if self.unreachable:
                raise OSError("unreachable")
            return getattr(self, "previous_status", {}).get(args[1], self.status)

        tree = getattr(self, "tree", Mock(sha=self.head, raw=Mock(side_effect=lambda *a: str(a).encode()),
                                         git=Mock(return_value="")))

        def output(*command, **kwargs):
            if command == (local.VMPAL, "--cli", "list", "--json"):
                return json.dumps({"vms": self.guests})
            return self.dirty

        with patch("sys.argv", ["acceptance", *args, "--pr", str(self.pr)]), \
                patch("builtins.print", side_effect=on_print), \
                patch.object(gate, "Tree", return_value=tree), \
                patch.object(gate, "request", return_value=(self.data, ["App/Sources/Test.swift"])), \
                patch.object(local, "require_protocol"), \
                patch.object(gate, "plan", return_value=dict(self.scope)), \
                patch.object(gate, "statuses", side_effect=history), patch.object(gate, "gh", side_effect=api), \
                patch.object(local, "output", side_effect=output), patch.object(local, "publish", side_effect=self.post), \
                patch.object(local, "packet", side_effect=self.render):
            local.main()

    def test_packet_write_cleanup_and_retry_do_not_overwrite_an_existing_file(self):
        path = self.work / "plan"
        command = ("plan", "--packet", str(path))
        render = self.render
        self.render = Mock(side_effect=ValueError("could not produce diff"))
        with self.assertRaisesRegex(ValueError, "produce diff"):
            self.command(*command)
        self.assertFalse(path.exists())
        self.render = render
        with patch.object(os, "fsync", side_effect=OSError("disk full")), self.assertRaisesRegex(OSError, "disk full"):
            self.command(*command)
        self.assertFalse(path.exists())
        self.command(*command)
        self.assertIn("Diff and assertions", path.read_text())
        path.write_text("existing file")
        with self.assertRaises(FileExistsError):
            self.command(*command)
        self.assertEqual(path.read_text(), "existing file")
        self.assertFalse(self.status)

    def test_retry_only_without_review_output(self):
        failure = subprocess.CalledProcessError(1, ["codex"])
        timeout = subprocess.TimeoutExpired(["codex"], 1200)
        def write_answer(command, **kwargs):
            output = command[command.index("--output-last-message") + 1]
            output.write_text(json.dumps(dict(head=self.head, approved=False, gaps=["[P1] Missing case"], causes=[dict(key="missing-case", kind="proof")], notes=[])))
        def fail_after_answer(command, **kwargs):
            write_answer(command, **kwargs)
            raise failure
        for errors in ([timeout], [failure, failure], []):
            calls = iter(errors)
            def run(command, **kwargs):
                error = next(calls, None)
                if error:
                    raise error
                (write_answer if errors else fail_after_answer)(command, **kwargs)
            with tempfile.TemporaryDirectory() as work, patch.object(subprocess, "run", side_effect=run) as process:
                dest = Path(work) / "result"
                if len(errors) == 1:
                    self.assertFalse(local.review(self.scope, "packet", dest, recovery=work)["approved"])
                else:
                    with self.assertRaises(subprocess.CalledProcessError):
                        local.review(self.scope, "packet", dest, recovery=work)
                    self.assertFalse(dest.exists())
                self.assertEqual(process.call_count, 2 if errors else 1)

    def test_empty_success_retries_inside_one_attempt(self):
        packet = self.work / "packet"
        self.command("plan", "--packet", str(packet))
        with local.review_history(self.pr) as (directory, _):
            first = directory / "round-1.json"

        def empty(command, **kwargs):
            # A successful CLI can either omit the output or leave a zero-byte file.
            if process.call_count == 2:
                (kwargs["cwd"] / "verdict.json").touch()

        with patch.object(subprocess, "run", side_effect=empty) as process, \
                self.assertRaisesRegex(ValueError, "no output after retry"):
            self.command("review", "--packet", str(packet))
        self.assertEqual(process.call_count, 2)
        self.assertEqual([s["state"] for s in self.status], ["failure", "pending"])
        self.assertFalse(list(directory.glob("round-*.json")))
        self.assertFalse(list(self.work.glob("packet.*.review.json")))

        def recover(command, **kwargs):
            output = kwargs["cwd"] / "verdict.json"
            if process.call_count == 1:
                output.touch()
                return
            output.write_text(json.dumps(dict(head=self.head, approved=True, analysis="Checked", gaps=[], notes=[],
                coverage=[dict(case="folders/add", observation="Row visible"),
                          dict(case="@release/folders", observation="Optimized build")])))

        with patch.object(subprocess, "run", side_effect=recover) as process:
            self.command("review", "--packet", str(packet))
        self.assertEqual(process.call_count, 2)
        self.assertEqual([s["state"] for s in self.status], ["success", "pending", "failure", "pending"])
        self.assertEqual(list(directory.glob("round-*.json")), [first])
        decision = json.loads(first.read_text())
        self.assertEqual((decision["round"], decision["attempt"], decision["approved"]), (1, self.status[1]["id"], True))

    def test_multiline_packet_to_independent_review(self):
        path = self.work / "input"
        self.command("plan", "--packet", str(path))
        original = path.read_bytes()

        def reviewer(command, *, cwd, input, **kwargs):
            self.assertEqual(command[:2], ["codex", "exec"])
            self.assertIn("--ephemeral", command)
            self.assertEqual(command[command.index("--sandbox") + 1], "read-only")
            self.assertEqual(input.encode(), original)
            schema_data = json.loads(command[command.index("--output-schema") + 1].read_text(encoding="utf-8"))
            self.assertIn("notes", schema_data["required"])
            self.assertEqual(schema_data["properties"]["notes"], {"type": "array", "items": {"type": "string"}})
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
            answer = json.dumps(dict(head=self.head, approved=True, analysis="Check a visible row.", gaps=[], notes=[],
                                     coverage=[dict(case="folders/add", observation="Row appears after add."),
                                               dict(case="@release/folders", observation="Build uses swiftc -O.")]))
            self.command("review", "--packet", str(path))
            self.assertEqual(process.call_count, 2)
            self.assertEqual(self.status[0]["state"], "success")
            self.assertEqual(self.status[0]["description"], gate.review_stamp(local.REPO, self.pr, self.scope))

    def test_severity_at_the_review_boundary(self):
        packet = self.work / "input"
        self.command("plan", "--packet", str(packet))
        result = dict(head=self.head, approved=True, analysis="Reviewed", gaps=[], notes=[],
                      coverage=[dict(case="folders/add", observation="Added row visible"),
                                dict(case="@release/folders", observation="swiftc -O")])

        def reviewer(command, **kwargs):
            command[command.index("--output-last-message") + 1].write_text(json.dumps(result))

        with patch.object(subprocess, "run", side_effect=reviewer):
            # Malformed responses cannot authorize or reserve a completed round.
            for field, finding in (("notes", "[P0] wrong target"), ("notes", "[P1] missing guard"),
                                   ("notes", "no label"), ("gaps", "[P2] extra variant"),
                                   ("gaps", "[P3] optional"), ("gaps", "[P1]  ")):
                result.update(approved=field == "notes", gaps=[], notes=[])
                result[field].append(finding)
                with self.subTest(finding=finding), self.assertRaisesRegex(ValueError, "severity"):
                    self.command("review", "--packet", str(packet))
                self.assertEqual(self.status[0]["state"], "failure")
                with local.review_history(self.pr) as (_, last):
                    self.assertIsNone(last)
                # Each invocation represents a separate malformed transport fixture.
                self.status.clear()
            result.update(approved=False, gaps=["[P0] wrong target", "[P1] missing guard"],
                          causes=[dict(key="target", kind="defect"), dict(key="guard", kind="proof")],
                          notes=["[P2] extra variant"])
            with self.assertRaisesRegex(ValueError, "did not approve"):
                self.command("review", "--packet", str(packet))
            self.assertEqual(self.status[0]["state"], "failure")
            with local.review_history(self.pr) as (_, last):
                self.assertEqual(last["gaps"], result["gaps"])
                self.assertEqual(last["causes"], result["causes"])
                self.assertEqual(last["analysis"], result["analysis"])
                self.assertFalse(last["approved"])
            second = self.work / "second"
            self.command("plan", "--packet", str(second))
            self.assertIn(gate.json_text(result["causes"]), second.read_text())
            self.assertIn(result["analysis"], second.read_text())
            saved = json.loads(next(self.work.glob("input.*.review.json")).read_text())
            self.assertEqual(saved["intent"], self.scope["intent"])
            self.assertEqual(saved["target"], self.scope["target"])

    def test_verdict_writes_are_exclusive_and_failed_writes_are_retryable(self):
        destination = self.work / "verdict.json"
        answer = json.dumps(dict(head=self.head, approved=True, analysis="Visible row", gaps=[], notes=[],
                                 coverage=[dict(case="folders/add", observation="New row"),
                                           dict(case="@release/folders", observation="Build uses swiftc -O.")]))

        def reviewer(command, **kwargs):
            command[command.index("--output-last-message") + 1].write_text(answer)

        with patch.object(subprocess, "run", side_effect=reviewer):
            with patch.object(os, "fsync", side_effect=OSError("disk full")), self.assertRaisesRegex(OSError, "disk full"):
                local.review(self.scope, "packet", destination)
            self.assertFalse(destination.exists())
            local.review(self.scope, "packet", destination)
            self.assertEqual(destination.read_text(), answer)
            destination.write_text("earlier verdict")
            with self.assertRaises(FileExistsError):
                local.review(self.scope, "packet", destination)
            self.assertEqual(destination.read_text(), "earlier verdict")

    def test_status_arguments_and_owner_round_trip_through_the_cli(self):
        # The CLI transport is local. Apply the actual jq projections to the
        # response format returned by the commits/statuses endpoints.
        repo, head, pr = local.REPO, self.head, self.pr
        stored = []
        posting = True

        def api(command, **kwargs):
            self.assertEqual(command[:2], ["gh", "api"])
            query = command[command.index("--jq") + 1]
            if "--paginate" in command:
                self.assertIn(f"repos/{repo}/commits/{head}/statuses", command)
                response = stored
            else:
                self.assertEqual(command[2], f"repos/{repo}/statuses/{head}")
                if not posting:
                    raise subprocess.CalledProcessError(1, command)
                fields = dict(command[i + 1].split("=", 1) for i, item in enumerate(command) if item == "-f")
                self.assertEqual(fields["target_url"], f"https://github.com/{repo}/pull/{pr}")
                response = dict(fields, creator={"id": 1}, id=41 + len(stored))
                stored.insert(0, response)
            return subprocess.run(["jq", "-r", query], input=json.dumps(response), text=True,
                                  check=True, capture_output=True).stdout

        with patch.object(subprocess, "check_output", side_effect=api):
            review = gate.review_stamp(repo, pr, self.scope)
            self.assertEqual(local.publish(pr, head, "review", "success", review), 41)
            attempt = local.publish(pr, head, "run", "pending", "Checking run")
            self.assertEqual(attempt, 42)
            record = dict(head=head, attempt=attempt, results={"folders": dict(artifact="1" * 64, mac=["add"], vm=["add"])})
            final = gate.acceptance_stamp(repo, pr, self.scope, record)
            local.publish(pr, head, "run", "success", final)
            self.assertEqual([(r["context"], r["state"], r["description"]) for r in stored], [
                ("duo/acceptance/4/run", "success", final),
                ("duo/acceptance/4/run", "pending", "Checking run"),
                ("duo/acceptance/4/review", "success", review)])
            body = DATED + gate.PREFIX + gate.json_text(record) + " -->"
            self.assertIn("verified", gate.verify(self.scope, repo, pr, 1, gate.statuses(repo, head), body))
            stored[0]["creator"]["id"] = 2
            with self.assertRaisesRegex(ValueError, "Unconfirmed"):
                gate.verify(self.scope, repo, pr, 1, gate.statuses(repo, head), body)
            posting = False
            with self.assertRaises(subprocess.CalledProcessError):
                local.publish(pr, head, "run", "pending", "Checking run")
            self.assertEqual(len(stored), 3)

    def test_failed_write_is_retryable_but_a_lost_reply_can_still_be_in_flight(self):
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
            with self.assertRaises(local.UnconfirmedPublication):
                run()
            self.assertTrue(path.exists())
            self.assertEqual(self.status[0]["state"], "pending")
            with self.assertRaisesRegex(ValueError, "Unconfirmed"):
                gate.verify(self.scope, local.REPO, self.pr, 1, self.status, DATED + path.read_text())

    def test_run_requires_a_general_suite_and_both_output_arguments(self):
        path = self.work / "record"
        with patch.object(local, "exercise") as build:
            for suites in ({}, {"scan-folders": ["add-folder"]}, {"folders": ["add"]}):
                self.scope["suites"] = suites
                self.status.clear()
                self.post(self.pr, self.head, "review", "success", gate.review_stamp(local.REPO, self.pr, self.scope))
                if suites.get("folders"):
                    for args in [("--vm", "guest"), ("--record", str(path))]:
                        with patch("sys.stderr"), self.assertRaises(SystemExit) as usage:
                            self.command("run", *args)
                        self.assertEqual(usage.exception.code, 2)
                else:
                    with self.assertRaisesRegex(ValueError, "No additional probes"):
                        self.command("run", "--vm", "guest", "--record", str(path))
                self.assertFalse(path.exists())
                self.assertEqual(len(self.status), 1)
            build.assert_not_called()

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

    def test_non_owner_and_dirty_scripts_cannot_review_or_run(self):
        packet, record = self.work / "packet", self.work / "record"
        self.command("plan", "--packet", str(packet))
        for account, dirty, message in (("2", "", "owner"), ("1", " M scripts/acceptance.py", "clean scripts")):
            self.authenticated, self.dirty = account, dirty
            for command in [("review", "--packet", str(packet)), ("run", "--vm", "test", "--record", str(record))]:
                with self.subTest(command=command[0], reason=message), patch.object(local, "review") as review, \
                        patch.object(local, "exercise") as build, self.assertRaisesRegex(ValueError, message):
                    self.command(*command)
                review.assert_not_called()
                build.assert_not_called()
                self.assertFalse(self.status)
                self.assertFalse(record.exists())

    def test_a_different_file_at_the_reserved_path_survives_failure(self):
        self.post(self.pr, self.head, "review", "success", gate.review_stamp(local.REPO, self.pr, self.scope))
        path = self.work / "record"

        def replace(plan, vm, attempt):
            path.unlink()
            path.write_text("different file")
            if interrupted:
                raise OSError("interrupted")
            return dict(head=self.head, attempt=attempt,
                        results={"folders": dict(artifact="1" * 64, mac=["add"], vm=["add"])})

        for interrupted, error, detail in [(True, OSError, "interrupted"), (False, ValueError, "replaced")]:
            with patch.object(local, "exercise", side_effect=replace), self.assertRaisesRegex(error, detail):
                self.command("run", "--vm", "guest", "--record", str(path))
            self.assertEqual(path.read_text(), "different file")
            self.assertEqual(self.status[0]["state"], "failure")
            path.unlink()

    def test_lost_success_for_a_different_attempt_or_owner_is_unconfirmed(self):
        path = self.work / "record"
        post = self.post

        def disconnect(*args):
            number = post(*args)
            if args[3] == "success":
                self.status[1].update(change)
                raise OSError("lost response")
            return number

        record = dict(head=self.head, attempt=2, results={"folders": dict(artifact="1" * 64, mac=["add"], vm=["add"])})
        self.post = disconnect
        for change in (dict(owner=2), dict(id=55)):
            self.status.clear()
            post(self.pr, self.head, "review", "success", gate.review_stamp(local.REPO, self.pr, self.scope))
            with patch.object(local, "exercise", return_value=record), self.assertRaises(local.UnconfirmedPublication):
                self.command("run", "--vm", "guest", "--record", str(path))
            self.assertEqual(path.read_text(), gate.PREFIX + gate.json_text(record) + " -->\n")
            with self.assertRaisesRegex(ValueError, "Unconfirmed"):
                gate.verify(self.scope, local.REPO, self.pr, 1, self.status, DATED + path.read_text())
            path.unlink()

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
        self.assertIn("verified", gate.verify(self.scope, local.REPO, self.pr, 1, self.status, DATED + path.read_text()))

    def test_revision_or_state_change_after_observation_removes_the_record(self):
        path = self.work / "record"
        original = self.data
        for change in [dict(head={"sha": "d" * 40}), dict(base={"ref": "main", "sha": "e" * 40}),
                       dict(base=dict(self.data["base"], ref="release")),
                       dict(body="## Intent\nDifferent goal"), dict(title="Other"), dict(state="closed")]:
            self.data = original
            self.status.clear()
            self.post(self.pr, self.head, "review", "success", gate.review_stamp(local.REPO, self.pr, self.scope))

            def finish(plan, vm, attempt):
                self.data = dict(original, **change)
                return dict(head=self.head, attempt=attempt,
                            results={"folders": dict(artifact="1" * 64, mac=["add"], vm=["add"])})

            with self.subTest(change=change), patch.object(local, "exercise", side_effect=finish), \
                    self.assertRaisesRegex(ValueError, "comparison changed"):
                self.command("run", "--vm", "guest", "--record", str(path))
            self.assertFalse(path.exists())
            self.assertEqual([s["state"] for s in self.status], ["failure", "pending", "success"])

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
            gate.verify(self.scope, local.REPO, self.pr, 1, self.status, DATED + path.read_text())

    def test_review_effort_defaults_to_medium_and_escalates_on_high_risk(self):
        recorded = []
        answer = json.dumps(dict(head=self.head, approved=True, analysis="Checked", gaps=[],
                                 notes=["[P2] Optional extra variant"],
                                 coverage=[dict(case="folders/add", observation="Row appears"),
                                           dict(case="@release/folders", observation="swiftc -O")]))

        def reviewer(command, **kwargs):
            recorded.append(command[command.index("-c") + 1])
            command[command.index("--output-last-message") + 1].write_text(answer)

        with patch.object(subprocess, "run", side_effect=reviewer):
            # Routine UI file -> medium
            self.scope["files"] = ["App/Sources/RemoteLinuxWorkbench.swift"]
            local.review(self.scope, "packet", self.work / "r1.json")
            # High-risk helper file -> high
            self.scope["files"] = ["App/Helper/HelperService.swift"]
            local.review(self.scope, "packet", self.work / "r2.json")
            # Explicit override -> high on routine file
            self.scope["files"] = ["App/Sources/RemoteLinuxWorkbench.swift"]
            local.review(self.scope, "packet", self.work / "r3.json", effort="high")
            # Explicit downward override -> medium on policy-only review
            policy_scope = dict(self.scope, files=[], suites={}, policy=["scripts/acceptance.py"])
            policy_answer = json.dumps(dict(
                head=self.head, approved=True, analysis="Checked policy", gaps=[], notes=[],
                coverage=[dict(case="@policy/" + name, observation="Verified " + name)
                          for name in ("selection", "allow", "block", "freshness", "cleanup")],
            ))
            answer = policy_answer
            local.review(policy_scope, "packet", self.work / "r4.json", effort="medium")
        self.assertEqual(recorded, [
            'model_reasoning_effort="medium"',
            'model_reasoning_effort="high"',
            'model_reasoning_effort="high"',
            'model_reasoning_effort="medium"',
        ])
        # Exercise --effort through the CLI command boundary (upward and downward).
        cli_efforts = []
        packet_path = self.work / "effort-packet"
        self.scope["files"] = ["App/Sources/RemoteLinuxWorkbench.swift"]
        self.command("plan", "--packet", str(packet_path))

        def cli_reviewer(command, **kwargs):
            cli_efforts.append(command[command.index("-c") + 1])
            command[command.index("--output-last-message") + 1].write_text(cli_answer)

        cli_answer = json.dumps(dict(head=self.head, approved=True, analysis="Checked", gaps=[],
                                     notes=["[P2] Non-blocking note", "[P3] Optional wording"],
                                     coverage=[dict(case="folders/add", observation="Row appears"),
                                               dict(case="@release/folders", observation="swiftc -O")]))
        printed = []
        with patch.object(subprocess, "run", side_effect=cli_reviewer):
            self.command("review", "--effort", "high", "--packet", str(packet_path),
                         on_print=lambda *a, **k: printed.append(" ".join(map(str, a))))
        self.assertTrue(any("Non-blocking review notes:" in line and "Non-blocking note" in line for line in printed))
        self.status.clear()
        self.scope = dict(self.scope, files=[], suites={}, policy=["scripts/acceptance.py"])
        policy_packet = self.work / "policy-effort-packet"
        self.command("plan", "--packet", str(policy_packet))
        cli_answer = json.dumps(dict(head=self.head, approved=True, analysis="Policy checked", gaps=[], notes=[],
                                     coverage=[dict(case="@policy/" + name, observation="Verified " + name)
                                               for name in ("selection", "allow", "block", "freshness", "cleanup")]))
        with patch.object(subprocess, "run", side_effect=cli_reviewer):
            self.command("review", "--effort", "medium", "--packet", str(policy_packet))
        self.assertEqual(cli_efforts, ['model_reasoning_effort="high"', 'model_reasoning_effort="medium"'])

    def test_scope_rounds_survive_new_heads_and_default_round_numbers(self):
        packet = self.work / "input"
        self.command("plan", "--packet", str(packet))
        calls = []
        self.render = lambda goal, *_, **kw: gate.json_text(kw)

        def reject(command, **kwargs):
            calls.append(json.loads(kwargs["input"].splitlines()[-1]))
            command[command.index("--output-last-message") + 1].write_text(json.dumps(dict(
                head=self.head, approved=False, analysis="Missing case", gaps=["[P1] error path"],
                causes=[dict(key="error-path", kind="proof")], notes=[], coverage=[])))

        with patch.object(subprocess, "run", side_effect=reject):
            with local.review_history(self.pr):
                with self.assertRaisesRegex(ValueError, "already|active"):
                    self.command("review", "--packet", str(packet))
            for i in range(3):
                self.head = str(i) * 40
                self.data["head"]["sha"] = self.head
                self.status.clear()
                # Independent GitHub attempts have different packet filenames.
                current = self.work / f"input-{i}"
                if i == 2:
                    with self.assertRaisesRegex(ValueError, "recurring"):
                        self.command("plan", "--packet", str(current))
                    with self.assertRaisesRegex(ValueError, "recurring"):
                        self.command("review", "--packet", str(packet))
                    break
                self.command("plan", "--packet", str(current))
                with self.assertRaisesRegex(ValueError, "did not approve"):
                    self.command("review", "--packet", str(current))
        self.assertEqual([c["review_round"] for c in calls], [1, 2])
        self.assertEqual([c["prior_gaps"] for c in calls], [[], ["[P1] error path"]])
        self.assertFalse(self.status)

    def test_diagnosis_command_persists_only_the_matching_goal_and_latest_round(self):
        rev = gate.revision(self.data)
        code = [dict(rev, round=n, kind="code", result="blocked", causes=[dict(key=f"row-{n}", kind="defect")])
                for n in range(1, 4)]
        directory = self.work / "scope-reviews" / local.REPO / str(self.pr)
        directory.mkdir(parents=True)
        latest = dict(rev, round=4, approved=False, gaps=["[P1] missing"], causes=[dict(key="row-3", kind="proof")])
        local.save_round(directory / "round-4.json", latest)
        note = "User confirmed the new outcome after independent verification."
        def log(n):
            with patch("sys.argv", ["flow", "log", "--pr", str(self.pr), "diagnosis",
                                    "--round", str(n), "--note", note]), patch.object(flow.os, "umask"):
                return flow.main()
        key = str(self.pr)
        ledger = self.work / "flow/pilot.json"
        with patch.object(flow, "STATE", self.work):
            for unrelated in (dict(target="next"), dict(intent="old")):
                with flow.ledger() as rows:
                    rows[key] = dict(status="paused", revisions=[rev],
                                     events=[dict(event, **unrelated) for event in code])
                before = ledger.read_bytes()
                with self.assertRaisesRegex(ValueError, "stalled|latest review"):
                    log(4)
                self.assertEqual(ledger.read_bytes(), before)
            with flow.ledger() as rows:
                rows[key]["events"] = code
            before = ledger.read_bytes()
            with self.assertRaisesRegex(ValueError, "stalled|latest review"):
                log(3)
            self.assertEqual(ledger.read_bytes(), before)
            self.assertEqual(log(4)["used"], 4)
            with flow.ledger() as rows:
                events = rows[key]["events"]
                self.assertEqual(events[:-1], code)
                decision = events[-1]
                self.assertEqual((decision["note"], decision["round"], decision["keys"]),
                                 (note, 4, ["row-3"]))
                for other in (dict(target="next"), dict(intent="old")):
                    mixed = [latest, dict(latest, **other)] + events + [dict(code[-1], **other)]
                    local.check_progress(local.progress_records(mixed, rev))
                self.assertEqual(flow.scope(key), [latest])

    def test_diagnosis_binds_both_histories_and_only_resumes_review(self):
        for change in (False, True):
            with self.subTest(change=change):
                self.pr += 1
                self.status = []
                self.diagnosed_repair(change)

    def diagnosed_repair(self, change):
        rev = gate.revision(self.data)
        folder = local.REVIEW_STATE / local.REPO / str(self.pr)
        folder.mkdir(parents=True)
        self.previous_status = {}
        ledger = local.REVIEW_STATE.parent / "flow/pilot.json"
        ledger.parent.mkdir(exist_ok=True)
        row = dict(status="active", revisions=[rev], events=[])
        for n in range(1, 4):
            old = dict(rev, head=str(n)*40, round=n)
            saved = dict(old, attempt=n, approved=False, gaps=["[P1] missing"],
                         causes=[dict(key="proof" if n != 2 else "other", kind="proof")])
            local.save_round(folder / f"round-{n}.json", saved)
            row["events"].append(dict(old, kind="code", result="blocked",
                                      causes=[dict(key="row", kind="defect")]))
        failed = dict(context=gate.context(self.pr, "review"), owner=1, state="failure")
        self.previous_status[old["head"]] = [failed, dict(failed, state="pending", id=3)]
        opts = ("--owner-follow-up", "--reason", "Verify repair", "--packet", str(self.work / f"fourth-{change}"))
        def save():
            ledger.write_text(json.dumps({str(self.pr): row}))
        def refused():
            save()
            with patch.object(local, "review") as model, self.assertRaisesRegex(ValueError, "recurring"):
                self.command("review", *opts)
            model.assert_not_called()
            self.assertFalse(self.status)
            self.assertFalse((folder / "round-4.json").exists())
        refused()
        args = argparse.Namespace(kind="diagnosis", round=3, result=None, seconds=None, cause=None,
                                  note="Independent checks verified both findings. User chose to continue.")
        with patch.object(flow, "scope", side_effect=lambda key: sorted(
                [json.loads(p.read_text()) for p in folder.glob("round-*.json")], key=lambda r: r["round"])):
            for invalid in (dict(round=1), dict(note=" "), dict(result="approved")):
                with patch.dict(vars(args), invalid), self.assertRaisesRegex(ValueError, "stalled|latest review"):
                    flow.record(str(self.pr), row, args, 10)
            flow.record(str(self.pr), row, args, 11)
            self.assertEqual(flow.summary(str(self.pr), row)["used"], 3)
        self.assertEqual(row["events"][-1]["keys"], ["proof", "row"])
        with patch.dict(row["events"][0], note="Changed evidence"):
            refused()
        local.save_round(folder / "round-3.json", dict(saved, gaps=["[P1] new evidence"]))
        refused()
        local.save_round(folder / "round-3.json", saved)
        save()
        with patch.dict(self.previous_status[old["head"]][1], id=8), self.assertRaisesRegex(ValueError, "failed owner"):
            self.command("plan", *opts)
        self.command("plan", *opts)
        self.assertFalse(self.status)
        verdict = dict(head=self.head, approved=True, analysis="Checked path", gaps=[], notes=[],
                       coverage=[dict(case="folders/add", observation="Row visible"),
                                 dict(case="@release/folders", observation="Optimized build")])
        def review(*args, **kwargs):
            if change:
                row["events"][0]["note"] = "Changed while reviewing"
                save()
            return verdict
        with patch.object(local, "review", side_effect=review) as model:
            if change:
                with self.assertRaisesRegex(ValueError, "recurring"):
                    self.command("review", *opts)
            else:
                self.command("review", *opts)
        model.assert_called_once()
        self.assertEqual(self.status[0]["state"], "failure" if change else "success")
        if not change:
            self.assertEqual(self.status[0]["description"], gate.review_stamp(local.REPO, self.pr, self.scope))
            fresh = json.loads((folder / "round-4.json").read_text())
            self.assertEqual((fresh["head"], fresh["attempt"], fresh["approved"]),
                             (self.head, self.status[1]["id"], True))
        self.assertEqual(json.loads((folder / "round-3.json").read_text()), saved)

    def test_cross_round_cause_validation_and_stalls(self):
        def decision(key, kind="proof"):
            return dict(gaps=["[P1] missing guard"], notes=[], causes=[dict(key=key, kind=kind)])
        a, b, c = decision("wrong-copy", "defect"), decision("backup"), decision("writer")
        for causes in ([], [dict(key=" ", kind="proof")], [dict(key="backup", kind="typo")],
                       b["causes"] * 2):
            with self.assertRaises(ValueError):
                local.fresh_verdict(json.dumps(dict(b, causes=causes, gaps=b["gaps"] * max(1, len(causes)))))
        local.check_progress([a, b, c])
        local.check_progress([a, dict(causes=[], gaps=[]), a])
        for middle in (a, b):
            with self.assertRaisesRegex(ValueError, "wrong-copy"):
                local.check_progress([a, middle, dict(a, gaps=["[P1] reworded finding"])])

    def test_interleaved_reviews_stall_before_launch_and_publication(self):
        ledger = local.REVIEW_STATE.parent / "flow/pilot.json"
        ledger.parent.mkdir()
        revision = gate.revision(self.data)
        cause = dict(key="wrong-row", kind="defect")
        first = dict(revision, round=1, attempt=1, approved=False, gaps=["[P1] row"], causes=[cause])
        with local.review_history(self.pr) as (folder, _):
            local.save_round(folder / "round-1.json", first)
        previous = self.work / "import"
        previous.write_text(json.dumps(first))
        def refused(events, *opts):
            ledger.write_text(json.dumps({str(self.pr): dict(events=events)}))
            with patch.object(local, "review") as reviewer, self.assertRaisesRegex(ValueError, "ask the user.*wrong-row"):
                self.command("review", "--packet", str(self.work / "none"), *opts)
            reviewer.assert_not_called()
            self.assertFalse(self.status)
            self.assertEqual([p.name for p in folder.glob("round-*.json")], ["round-1.json"])
        refused([], "--round", "3", "--previous-verdict", str(previous))
        refused([dict(revision, kind="dispute", round=1, keys=["wrong-row"])])
        second = dict(revision, head="d"*40, kind="preflight", round=2, result="blocked", causes=[cause])
        refused([second])
        refused([dict(second, causes=[dict(key="other", kind="proof")]), dict(second, round=3, kind="code")])

    def log_decision(self, row, kind, number, key=None, previous=None, imported_round=None):
        folder = local.REVIEW_STATE / local.REPO / str(self.pr)
        ledger = local.REVIEW_STATE.parent / "flow/pilot.json"
        ledger.parent.mkdir(exist_ok=True)
        args = argparse.Namespace(kind=kind, round=number, result=None, seconds=None, previous_verdict=previous, imported_round=imported_round,
                                  cause=[("defect", key)] if key else [], note="User specified expected behavior")
        with patch.object(flow, "scope", return_value=local.read_rounds(folder)):
            flow.record(str(self.pr), row, args, 10)
        ledger.write_text(json.dumps({str(self.pr): row}))

    def approve_packet(self, *opts):
        self.command("plan", *opts)
        self.assertFalse(self.status)
        verdict = dict(head=self.head, approved=True, analysis="Checked", gaps=[], notes=[],
                       coverage=[dict(case="folders/add", observation="Visible row"),
                                 dict(case="@release/folders", observation="Optimized build")])
        with patch.object(local, "review", return_value=verdict) as model:
            self.command("review", *opts)
        model.assert_called_once()
        self.assertEqual(self.status[0]["state"], "success")

    def test_legacy_diagnosis_requires_original_pr_and_evidence(self):
        rev = gate.revision(self.data)
        code = [dict(rev, kind="code", round=n, causes=[dict(key="row", kind="defect")]) for n in (1, 2, 3)]
        digest = hashlib.sha256(gate.json_text([str(self.pr), [], code]).encode()).hexdigest()
        old = dict(kind="diagnosis", diagnosed_round=3, history=digest, keys=["row"], note="Confirmed")
        records = code + [old]
        local.check_progress(local.progress_records(records, rev, pr=self.pr))
        for pr, extra in [(self.pr + 1, []), (self.pr, [dict(rev, kind="dispute", round=3, keys=["row"])])]:
            with self.assertRaisesRegex(ValueError, "ask the user"):
                local.check_progress(local.progress_records(records + extra, rev, pr=pr))
        with patch.dict(code[1], note="Changed"), self.assertRaisesRegex(ValueError, "ask the user"):
            local.check_progress(local.progress_records(records, rev, pr=self.pr))

    def test_legacy_peer_diagnosis_survives_current_scope_publication(self):
        rev = gate.revision(self.data)
        code = [dict(rev, kind="code", round=n, head=self.head if n == 3 else str(n)*40,
                     result="blocked", note="Peer finding", causes=[dict(key="other" if n == 2 else "row", kind="defect")])
                for n in (1, 2, 3)]
        digest = hashlib.sha256(gate.json_text([str(self.pr), [], code]).encode()).hexdigest()
        old = dict(kind="diagnosis", diagnosed_round=3, history=digest, keys=["row"], note="Confirmed")
        ledger = local.REVIEW_STATE.parent / "flow/pilot.json"
        ledger.parent.mkdir()
        ledger.write_text(json.dumps({str(self.pr): dict(events=code + [old], revisions=[dict(rev, head=e["head"]) for e in code])}))
        self.approve_packet("--packet", str(self.work / "scope"))
        with local.review_history(self.pr) as (folder, last):
            self.assertEqual(last["round"], 3)
            history = local.read_rounds(folder) + code + [old]
        local.check_progress(local.progress_records(history, rev, pr=self.pr))
        with patch.dict(code[0], note="changed"), self.assertRaisesRegex(ValueError, "ask the user"):
            local.check_progress(local.progress_records(history, rev, pr=self.pr))
        self.assertEqual(local.pilot_entry(self.pr)["events"], code + [old])

    def test_prior_round_based_diagnosis_preserves_exact_findings(self):
        rev = gate.revision(self.data)
        findings = [dict(rev, round=n, kind="code", result="blocked", causes=[dict(key=k, kind="proof")])
                    for n, k in enumerate(("unrelated", "row"), 1)]
        findings.append(dict(rev, kind="dispute", round=2, keys=["row"]))
        evidence = sorted(gate.json_text(r) for r in findings)
        digest = hashlib.sha256(gate.json_text(evidence).encode()).hexdigest()
        old = dict(rev, kind="diagnosis", round=2, history=digest, keys=[], disputes=["row"], note="Confirmed")
        local.check_progress(findings + [old])
        with patch.dict(findings[1], note="changed"), self.assertRaisesRegex(ValueError, "ask the user"):
            local.check_progress(findings + [old])

    def test_new_unrelated_scope_finding_does_not_reopen_peer_dispute(self):
        rev = gate.revision(self.data)
        peer = dict(rev, kind="code", round=1, result="blocked", causes=[dict(key="row", kind="defect")])
        row = dict(status="active", revisions=[rev], events=[peer])
        self.log_decision(row, "dispute", 1, "row")
        self.log_decision(row, "diagnosis", 1)
        opts = ("--packet", str(self.work / "first"))
        self.command("plan", *opts)
        rejection = dict(head=self.head, approved=False, gaps=["[P1] other"], notes=[], coverage=[],
                         causes=[dict(key="other", kind="proof")])
        with patch.object(local, "review", return_value=rejection), self.assertRaisesRegex(ValueError, "did not approve"):
            self.command("review", *opts)
        self.previous_status = {self.head: self.status}
        self.status = []
        self.data["head"]["sha"] = self.head = "2"*40
        self.approve_packet("--packet", str(self.work / "second"))
        self.assertEqual(local.pilot_entry(self.pr)["events"], row["events"])

    def test_peer_disputes_require_an_exact_decision_before_scope(self):
        rev = gate.revision(self.data)
        event = dict(rev, kind="code", round=1, result="blocked", note="Both disputed",
                     causes=[dict(key=k, kind="defect") for k in ("row", "path")])
        row = dict(status="active", revisions=[rev], events=[event])
        opts = ("--packet", str(self.work / "scope"))
        for key in ("row", "path"):
            self.log_decision(row, "dispute", 1, key)
            with patch.object(local, "review") as model, self.assertRaisesRegex(ValueError, "ask the user.*" + key):
                self.command("review", *opts)
            model.assert_not_called()
            self.assertFalse(self.status)
            with local.review_history(self.pr) as (_, last):
                self.assertIsNone(last)
            self.log_decision(row, "diagnosis", 1)
        self.approve_packet(*opts)

    def test_handoff_cannot_hide_prior_dispute(self):
        rev = gate.revision(self.data)
        event = dict(rev, kind="code", round=1, result="blocked", note="Disputed",
                     causes=[dict(key="row", kind="defect")])
        row = dict(status="active", revisions=[rev], events=[event])
        with local.review_history(self.pr) as (folder, _):
            local.save_round(folder / "round-1.json", dict(rev, round=1, attempt=1, approved=True, gaps=[]))
        self.log_decision(row, "dispute", 1, "row")
        prior = self.work / "prior"
        prior.write_text(json.dumps(dict(approved=False, gaps=["[P1] proof"], causes=[dict(key="path", kind="proof")])))
        opts = ("--round", "3", "--previous-verdict", str(prior), "--packet", str(self.work / "scope"))
        with self.assertRaisesRegex(ValueError, "ask the user.*row"):
            self.command("plan", *opts)
        self.assertFalse(self.status)
        self.log_decision(row, "diagnosis", 1)
        self.approve_packet(*opts)

    def test_imported_repeat_shares_round_with_code(self):
        for later in (False, True):
            with self.subTest(later=later):
                self.pr += 1
                self.status = []
                self.imported_repeat(later)

    def imported_repeat(self, later):
        rev = gate.revision(self.data)
        prior = dict(rev, approved=False, gaps=["[P1] proof"], causes=[dict(key="path", kind="proof")])
        with local.review_history(self.pr) as (folder, _):
            local.save_round(folder / "round-1.json", dict(prior, round=1, attempt=1))
        event = dict(rev, head="a"*40, kind="code", round=2, result="blocked", note="Peer",
                     causes=[dict(key="row", kind="defect")])
        # The pilot can still be on H2 while the runner plans H3.
        row = dict(status="active", revisions=[dict(rev, head=event["head"])], events=[event])
        ledger = local.REVIEW_STATE.parent / "flow/pilot.json"
        if later:
            row["revisions"].append(rev)
            row["events"].append(dict(rev, kind="preflight", round=3, result="blocked", note="New cause",
                                      causes=[dict(key="other", kind="proof")]))
        ledger.parent.mkdir(exist_ok=True)
        ledger.write_text(json.dumps({str(self.pr): row}))
        previous = self.work / "prior"
        imported = dict(prior, head=event["head"], gaps=["[P1] reworded"])
        if later:
            imported.update(gaps=imported["gaps"] + ["[P1] another issue"],
                            causes=prior["causes"] + [dict(key="other", kind="proof")])
        previous.write_text(json.dumps(imported))
        opts = ("--round", "3", "--previous-verdict", str(previous), "--packet", str(self.work / f"scope-{later}"))
        with self.assertRaisesRegex(ValueError, "ask the user.*path"):
            self.command("plan", *opts)
        with self.assertRaisesRegex(ValueError, "No stalled"):
            self.log_decision(row, "diagnosis", 2)
        self.log_decision(row, "diagnosis", 2, previous=previous)
        if later:
            with self.assertRaisesRegex(ValueError, "ask the user.*other"):
                self.command("plan", *opts)
            self.assertFalse(self.status)
            self.log_decision(row, "diagnosis", 3, previous=previous, imported_round=2)
            self.assertEqual(row["events"][-1]["keys"], ["other"])
            self.assertEqual(row["events"][1]["round"], 3)
        self.render = lambda goal, *_, **kw: gate.json_text(kw)
        self.approve_packet(*opts)
        self.assertIn("[P1] reworded", Path(opts[-1]).read_text())
        self.assertEqual(local.read_rounds(folder)[1]["gaps"], imported["gaps"])
        self.assertEqual(local.pilot_entry(self.pr)["events"][0], event)
        self.assertEqual(local.read_rounds(folder)[1]["causes"], imported["causes"])

    def test_rejected_early_sync_remains_a_source_through_publication(self):
        rev = gate.revision(self.data)
        with local.review_history(self.pr) as (folder, _):
            for n in range(1, 4):
                local.save_round(folder / f"round-{n}.json", dict(rev, round=n, head=str(n)*40, attempt=n,
                    approved=n == 1, owner_sync=n == 2, sync_repair=n == 3,
                    gaps=[] if n == 1 else ["[P1] missing"], causes=[] if n == 1 else [dict(key=f"path-{n}", kind="proof")]))
        failed = dict(context=gate.context(self.pr, "review"), owner=1, state="failure")
        self.previous_status = {str(n)*40: [failed, dict(failed, state="pending", id=n)] for n in (2, 3)}
        second = self.previous_status["2"*40][1]
        opts = ("--packet", str(self.work / "repair"))
        with patch.dict(second, id=9), self.assertRaisesRegex(ValueError, "round 2"):
            self.command("plan", *opts)
        self.command("plan", *opts)
        def supersede(*args, **kwargs):
            second["id"] = 9
            return dict(head=self.head, approved=True, analysis="Verified", gaps=[], notes=[],
                        coverage=[dict(case="folders/add", observation="Visible row"),
                                  dict(case="@release/folders", observation="Optimized build")])
        with patch.object(local, "review", side_effect=supersede), self.assertRaisesRegex(ValueError, "round 2"):
            self.command("review", *opts)
        self.assertEqual([s["state"] for s in self.status], ["failure", "pending"])

    def test_scoped_peer_before_timeout_allows_first_assessment_on_repair(self):
        rev = dict(gate.revision(self.data), requires_scope=True)
        peer = dict(rev, kind="code", round=1, result="blocked", note="Peer",
                    causes=[dict(key="missing-row", kind="proof")])
        ledger = local.REVIEW_STATE.parent / "flow/pilot.json"
        ledger.parent.mkdir()
        row = dict(revisions=[rev], events=[peer])
        ledger.write_text(json.dumps({str(self.pr): row}))
        opts = ("--packet", str(self.work / "timeout"))
        self.command("plan", *opts)
        with patch.object(local, "review", side_effect=TimeoutError), self.assertRaises(TimeoutError):
            self.command("review", *opts)
        self.previous_status = {self.head: self.status}
        self.status = []
        self.data["head"]["sha"] = self.head = "d"*40
        row["revisions"].append(gate.revision(self.data))
        ledger.write_text(json.dumps({str(self.pr): row}))
        packet = self.work / "repair"
        self.render = Mock(return_value="Full review")
        self.approve_packet("--packet", str(packet))
        self.assertEqual(self.render.call_args.kwargs, dict(review_round=1, prior_gaps=()))
        self.assertIn("missing-row", packet.read_text())
        self.assertEqual(local.pilot_entry(self.pr)["events"], [peer])
        with local.review_history(self.pr) as (folder, _):
            self.assertEqual([r["round"] for r in local.read_rounds(folder)], [2])

        # The same peer must still account for the missing first scope file
        # when a later scoped repair verifies the full chain.
        third = dict(rev, head="3"*40, round=3, approved=False, gaps=["[P1] proof"], attempt=3)
        local.save_round(folder / "round-3.json", third)
        failed = dict(context=gate.context(self.pr, "review"), owner=1, state="failure")
        self.previous_status[third["head"]] = [failed, dict(failed, state="pending", id=3)]
        self.data["head"]["sha"] = self.head = "4"*40
        self.status = []
        self.approve_packet("--packet", str(self.work / "fourth"))
        self.assertEqual([r["round"] for r in local.read_rounds(folder)], [2, 3, 4])

    def test_full_carry_before_unscoped_third_round(self):
        rev = gate.revision(self.data)
        old = dict(rev, head="3"*40, requires_scope=False)
        event = dict(old, kind="code", round=3, result="blocked", note="Peer",
                     causes=[dict(key="row", kind="defect")])
        ledger = local.REVIEW_STATE.parent / "flow/pilot.json"
        ledger.parent.mkdir()
        carry = dict(kind="carry", round=2, note="Both prior reviews")
        for item in (dict(carry, note=""), carry):
            ledger.write_text(json.dumps({str(self.pr): dict(revisions=[old, rev], events=[item, event])}))
            opts = ("--packet", str(self.work / "scope"))
            if not item["note"]:
                with self.assertRaisesRegex(ValueError, "two carried"):
                    self.command("plan", *opts)
                continue
            self.approve_packet(*opts)
            self.assertEqual(local.pilot_entry(self.pr)["events"], [carry, event])
            with local.review_history(self.pr) as (folder, _):
                self.assertEqual([r["round"] for r in local.read_rounds(folder)], [4])

    def test_early_return_to_scope_after_code_only_repair(self):
        rev = gate.revision(self.data)
        with local.review_history(self.pr) as (folder, _):
            first = dict(rev, round=1, head="1"*40, attempt=1, approved=False, gaps=["[P1] previous"])
            local.save_round(folder / "round-1.json", first)
        old = dict(rev, head="2"*40, requires_scope=False)
        event = dict(old, kind="code", round=2, result="blocked", note="Peer",
                     causes=[dict(key="restore-row", kind="defect")])
        ledger = local.REVIEW_STATE.parent / "flow/pilot.json"
        ledger.parent.mkdir()
        ledger.write_text(json.dumps({str(self.pr): dict(revisions=[old, rev], events=[event])}))
        self.render = Mock(return_value="Full review")
        packet = self.work / "scope"
        self.approve_packet("--packet", str(packet))
        self.assertEqual(self.render.call_args.kwargs, dict(review_round=1, prior_gaps=()))
        self.assertIn("restore-row", packet.read_text())
        self.assertEqual(local.read_rounds(folder)[0], first)
        self.assertEqual(local.read_rounds(folder)[1]["round"], 3)
        self.assertEqual(local.pilot_entry(self.pr)["events"], [event])

    def test_early_code_only_approval_requires_verified_sync(self):
        rev = gate.revision(self.data)
        revisions = [dict(rev, head=str(n)*40, requires_scope=False) for n in range(1, 4)]
        events = [dict(old, kind="code", round=n, result="blocked", note="Peer",
                       causes=[dict(key=f"row-{n}", kind="defect")]) for n, old in enumerate(revisions, 1)]
        events[1].update(result="approved", causes=[])
        ledger = local.REVIEW_STATE.parent / "flow/pilot.json"
        ledger.parent.mkdir()
        def save():
            legacy = dict(revisions[1])
            del legacy["requires_scope"]
            ledger.write_text(json.dumps({str(self.pr): dict(revisions=[legacy] + revisions + [rev], events=events)}))
        save()
        opts = ("--packet", str(self.work / "scope"))
        with self.assertRaisesRegex(ValueError, "unchanged approved"):
            self.command("plan", *opts)
        self.assertFalse(self.status)
        revisions[1]["base"] = events[1]["base"] = "a"*40
        save()
        self.tree = Mock(sha=self.head)
        self.tree.git.side_effect = lambda op, *args: args[0] if op == "merge-base" else ""
        self.tree.raw.side_effect = lambda *args: str(args).encode()
        with self.assertRaisesRegex(ValueError, "unchanged approved"):
            self.command("plan", *opts)
        self.tree.raw.side_effect = lambda *args: b"new" if args[-1].endswith(self.head) else b"old"
        self.approve_packet(*opts)
        self.assertEqual(local.pilot_entry(self.pr)["events"], events)

    def test_code_only_history_keeps_approved_sync_source(self):
        rev = gate.revision(self.data)
        revisions = [dict(rev, head=str(n)*40, base="a"*40 if n < 5 else rev["base"],
                          requires_scope=False) for n in range(1, 6)]
        events = [dict(old, kind="code", round=n, result="blocked", note="Peer",
                       causes=[dict(key=f"row-{n}", kind="defect")]) for n, old in enumerate(revisions, 1)]
        events[3].update(result="approved", causes=[])
        ledger = local.REVIEW_STATE.parent / "flow/pilot.json"
        ledger.parent.mkdir()
        ledger.write_text(json.dumps({str(self.pr): dict(revisions=revisions + [rev], events=events)}))
        opts = ("--packet", str(self.work / "scope"))
        with self.assertRaisesRegex(ValueError, "unchanged approved"):
            self.command("plan", *opts)
        self.render = Mock(return_value="Full review")
        self.tree = Mock(sha=self.head)
        self.tree.git.side_effect = lambda op, *args: args[0] if op == "merge-base" else ""
        self.tree.raw.side_effect = lambda *args: b"new" if args[-1].endswith(self.head) else b"old"
        self.approve_packet(*opts)
        self.tree.git.assert_any_call("merge-base", revisions[3]["base"], revisions[4]["base"])
        self.tree.git.assert_any_call("merge-base", revisions[4]["base"], revisions[4]["head"])
        self.assertEqual(local.pilot_entry(self.pr)["events"], events)
        self.assertIn("row-5", Path(opts[-1]).read_text())
        self.assertEqual(self.render.call_args.kwargs["review_round"], 1)
        with local.review_history(self.pr) as (_, last):
            self.assertEqual(last["round"], 6)

    def test_code_only_blocker_cannot_hide_partial_carry_or_reused_head(self):
        rev = gate.revision(self.data)
        old = dict(rev, head="3"*40, requires_scope=False)
        event = dict(old, kind="code", round=3, result="blocked", note="Peer",
                     causes=[dict(key="row", kind="defect")])
        ledger = local.REVIEW_STATE.parent / "flow/pilot.json"
        ledger.parent.mkdir()
        partial = [dict(kind="carry", round=1, note="One only"),
                   dict(rev, kind="code", head="2"*40, round=2, result="approved", note="Peer")]
        for prefix in (partial, []):
            ledger.write_text(json.dumps({str(self.pr): dict(revisions=[old, rev], events=prefix + [event])}))
            if not prefix:
                with local.review_history(self.pr) as (folder, _):
                    for n in (1, 2):
                        local.save_round(folder / f"round-{n}.json", dict(rev, round=n, attempt=n,
                            head=self.head if n == 1 else "2"*40, approved=False, gaps=["[P1] missing"]))
            with self.assertRaisesRegex(ValueError, "completed scope" if prefix else "new head"):
                self.command("plan", "--packet", str(self.work / "scope"))
            self.assertFalse(self.status)

    def test_return_to_scope_after_code_only_repair(self):
        rev = gate.revision(self.data)
        with local.review_history(self.pr) as (folder, _):
            for n in range(1, 4):
                local.save_round(folder / f"round-{n}.json", dict(rev, round=n, head=str(n)*40, attempt=n,
                    approved=False, gaps=["[P1] missing"]))
        failed = dict(context=gate.context(self.pr, "review"), owner=1, state="failure")
        self.previous_status = {"3"*40: [failed, dict(failed, state="pending", id=3)]}
        old = dict(rev, head="4"*40, requires_scope=False)
        event = dict(old, kind="code", round=4, result="blocked", note="Peer",
                     causes=[dict(key="row", kind="defect")])
        ledger = local.REVIEW_STATE.parent / "flow/pilot.json"
        ledger.parent.mkdir()
        opts = ("--packet", str(self.work / "scope"))
        def save(source, peer):
            ledger.write_text(json.dumps({str(self.pr): dict(revisions=[source, rev], events=[peer])}))
        for source, peer in [(dict(old, requires_scope=True), event), (old, dict(event, intent="other")),
                             (old, dict(event, result="approved")), (old, dict(event, causes=[]))]:
            save(source, peer)
            with self.assertRaises(ValueError):
                self.command("plan", *opts)
        save(old, event)
        with patch.dict(self.previous_status["3"*40][1], id=9), self.assertRaisesRegex(ValueError, "round 3"):
            self.command("plan", *opts)
        self.render = Mock(return_value="Full review")
        self.approve_packet(*opts)
        self.assertEqual(self.render.call_args.kwargs["review_round"], 1)
        self.assertIn("row", Path(opts[-1]).read_text())
        self.assertEqual([r["round"] for r in local.read_rounds(folder)], [1, 2, 3, 5])
        self.assertEqual(local.pilot_entry(self.pr)["events"], [event])

    def test_early_sync_falls_back_to_full_review_on_new_goal_or_missing_old_tree(self):
        old = dict(gate.revision(self.data), head="d"*40, base="e"*40, round=1,
                   approved=True, gaps=[], attempt=2)
        self.render = Mock(return_value="Full review")
        with local.review_history(self.pr) as (folder, _):
            local.save_round(folder / "round-1.json", old)
        with patch.object(local, "patch_changes", side_effect=subprocess.CalledProcessError(1, "git")):
            self.command("plan", "--packet", str(self.work / "fresh"))
            self.assertEqual(self.render.call_args.kwargs["review_round"], 1)
        self.data["title"] = "Revised goal"
        for n, record in enumerate([old, dict(old, round=2, owner_sync=True, approved=False, gaps=["old"])]):
            local.save_round(folder / f"round-{n+1}.json", record)
            with patch.object(local, "patch_changes", side_effect=AssertionError("Attempted stale sync")):
                path = self.work / f"fresh-{n}"
                self.command("plan", "--packet", str(path))
                self.assertEqual(path.read_text(), "Full review")
                self.assertEqual(self.render.call_args.kwargs["review_round"], 1)

        rejection = dict(head=self.head, approved=False, gaps=["[P1] new issue"], notes=[], coverage=[],
                         causes=[dict(key="new-finding", kind="proof")])
        with patch.object(local, "review", return_value=rejection), self.assertRaisesRegex(ValueError, "did not approve"):
            self.command("review", "--packet", str(path))
        self.previous_status = {self.head: self.status}
        pending = self.status[1]
        self.status = []
        self.data["head"]["sha"] = self.head = "4"*40
        opts = ("--packet", str(self.work / "fourth"))
        with patch.dict(pending, id=123), self.assertRaisesRegex(ValueError, "round 3"):
            self.command("plan", *opts)
        self.approve_packet(*opts)
        history = local.read_rounds(folder)
        self.assertEqual(history[:2], [old, record])
        self.assertEqual([r["approved"] for r in history[2:]], [False, True])

    def test_old_goal_peer_before_revised_scope_rejection(self):
        original = gate.revision(self.data)
        first = dict(original, round=1, head="1"*40, attempt=1, approved=False, gaps=["[P1] first"])
        with local.review_history(self.pr) as (folder, _):
            local.save_round(folder / "round-1.json", first)
        old = dict(original, head="2"*40, requires_scope=False)
        event = dict(old, kind="code", round=2, result="blocked", note="Peer",
                     causes=[dict(key="old-goal", kind="defect")])
        self.data["title"] = "Revised goal"
        rev = gate.revision(self.data)
        ledger = local.REVIEW_STATE.parent / "flow/pilot.json"
        ledger.parent.mkdir()
        row = dict(revisions=[old, rev], events=[event])
        ledger.write_text(json.dumps({str(self.pr): row}))
        self.render = Mock(return_value="Full review")
        packet = self.work / "third"
        self.command("plan", "--packet", str(packet))
        self.assertEqual(self.render.call_args.kwargs["review_round"], 1)
        self.assertNotIn("old-goal", packet.read_text())
        rejection = dict(head=self.head, approved=False, gaps=["[P1] revised issue"], notes=[], coverage=[],
                         causes=[dict(key="new-finding", kind="proof")])
        with patch.object(local, "review", return_value=rejection), self.assertRaisesRegex(ValueError, "did not approve"):
            self.command("review", "--packet", str(packet))
        self.previous_status = {self.head: self.status}
        pending = self.status[1]
        self.status = []
        self.data["head"]["sha"] = self.head = "4"*40
        opts = ("--packet", str(self.work / "fourth"))
        with patch.dict(pending, id=123), self.assertRaisesRegex(ValueError, "round 3"):
            self.command("plan", *opts)
        self.approve_packet(*opts)
        self.assertEqual(local.pilot_entry(self.pr), row)
        history = local.read_rounds(folder)
        self.assertEqual(history[0], first)
        self.assertEqual([(r["round"], r["approved"]) for r in history], [(1, False), (3, False), (4, True)])

    def test_scope_rejection_separates_nonadjacent_peer_reviews(self):
        rev = gate.revision(self.data)
        second = dict(rev, head="2"*40, round=2, attempt=2, approved=False, gaps=["[P1] missing"])
        with local.review_history(self.pr) as (folder, _):
            local.save_round(folder / "round-2.json", second)
        revisions = [dict(rev, head=str(n)*40, requires_scope=False) for n in (1, 3)]
        events = [dict(revisions[0], kind="code", round=1, result="approved", note="Verified"),
                  dict(revisions[1], kind="code", round=3, result="blocked", note="Peer",
                       causes=[dict(key="new-blocker", kind="defect")])]
        ledger = local.REVIEW_STATE.parent / "flow/pilot.json"
        ledger.parent.mkdir()
        ledger.write_text(json.dumps({str(self.pr): dict(revisions=revisions + [rev], events=events)}))
        self.render = Mock(return_value="Full review")
        packet = self.work / "fourth"
        self.approve_packet("--packet", str(packet))
        self.assertEqual(self.render.call_args.kwargs["review_round"], 1)
        self.assertIn("new-blocker", packet.read_text())
        self.assertEqual(local.pilot_entry(self.pr)["events"], events)
        self.assertEqual(local.read_rounds(folder)[0], second)
        self.assertEqual(local.read_rounds(folder)[1]["round"], 4)

    def test_early_peer_approval_before_new_scope_rejection(self):
        rev = gate.revision(self.data)
        with local.review_history(self.pr) as (folder, _):
            for n in (1, 3):
                local.save_round(folder / f"round-{n}.json", dict(rev, round=n, head=str(n)*40,
                                 attempt=n, approved=False, gaps=["[P1] missing"]))
        old = dict(rev, head="2"*40, requires_scope=False)
        event = dict(old, kind="code", round=2, result="approved", note="Checked")
        ledger = local.REVIEW_STATE.parent / "flow/pilot.json"
        ledger.parent.mkdir()
        ledger.write_text(json.dumps({str(self.pr): dict(revisions=[old, rev], events=[event])}))
        failed = dict(context=gate.context(self.pr, "review"), owner=1, state="failure")
        self.previous_status = {"3"*40: [failed, dict(failed, state="pending", id=3)]}
        self.approve_packet("--packet", str(self.work / "fourth"))
        self.assertEqual(local.pilot_entry(self.pr)["events"], [event])

    def test_early_approved_sync_does_not_hide_later_rejection(self):
        rev = gate.revision(self.data)
        with local.review_history(self.pr) as (folder, _):
            for n in range(1, 4):
                local.save_round(folder / f"round-{n}.json", dict(rev, round=n, head=str(n)*40, attempt=n,
                    approved=n != 3, owner_sync=n == 2, gaps=[] if n != 3 else ["[P1] missing"]))
        failed = dict(context=gate.context(self.pr, "review"), owner=1, state="failure")
        self.previous_status = {"3"*40: [failed, dict(failed, state="pending", id=3)]}
        packet = self.work / "repair"
        self.command("plan", "--packet", str(packet))
        self.assertIn("Focused follow-up round 4", packet.read_text())
        self.assertFalse(self.status)

    def test_approved_scope_can_follow_exact_blocked_code_or_preflight(self):
        for kind in ("code", "preflight"):
            with self.subTest(kind=kind):
                self.pr += 1
                self.status = []
                self.check_split_decision(kind)

    def check_split_decision(self, kind):
        old = dict(self.scope, head="3"*40)
        with local.review_history(self.pr) as (directory, _):
            for n in (1, 2, 3):
                local.save_round(directory / f"round-{n}.json", dict(old, head=str(n)*40, round=n, attempt=n,
                                 approved=n == 3, gaps=[] if n == 3 else ["old gap"]))
        ledger = local.REVIEW_STATE.parent / "flow/pilot.json"
        ledger.parent.mkdir(exist_ok=True)
        block = dict(old, kind=kind, round=3, result="blocked", note="private note",
                     causes=[dict(key="path-separator", kind="defect")])
        def save(event):
            ledger.write_text(json.dumps({str(self.pr): dict(revisions=[old], events=[event])}))
        success = dict(context=gate.context(self.pr, "review"), owner=1, state="success",
                       description=gate.review_stamp(local.REPO, self.pr, old))
        pending = dict(success, state="pending", id=3)
        self.previous_status = {old["head"]: [success, pending]}
        packet = self.work / kind
        opts = ("--packet", str(packet))
        for change in (dict(base="wrong"), dict(head="wrong"), dict(intent="changed"), dict(target="other"),
                       dict(round=2), dict(causes=[]), dict(result="approved"), dict(note=" ")):
            save(dict(block, **change))
            with self.assertRaises(ValueError):
                self.command("plan", *opts)
            self.assertFalse(packet.exists())
        save(block)
        with patch.dict(success, description="other"), self.assertRaisesRegex(ValueError, "matching independent"):
            self.command("plan", *opts)
        with patch.object(local, "patch_changes", return_value=b"same"), self.assertRaisesRegex(ValueError, "changed PR diff"):
            self.command("plan", *opts)
        self.command("plan", *opts)
        self.assertIn("path-separator", packet.read_text())
        self.assertNotIn("private note", packet.read_text())
        self.assertFalse(self.status)
        def decide(*args, **kwargs):
            if kind == "preflight":
                pending["id"] += 1
            return dict(head=self.head, approved=True, analysis="Verified", gaps=[], notes=[], causes=[],
                        coverage=[dict(case="folders/add", observation="Row visible"),
                                  dict(case="@release/folders", observation="Optimized build")])
        with patch.object(local, "review", side_effect=decide) as reviewer:
            if kind == "preflight":
                with self.assertRaisesRegex(ValueError, "matching independent"):
                    self.command("review", *opts)
            else:
                self.command("review", *opts)
        reviewer.assert_called_once()
        self.assertEqual(reviewer.call_args.kwargs["review_round"], 4)
        self.assertEqual(self.status[0]["state"], "success" if kind == "code" else "failure")
        self.assertTrue(json.loads((directory / "round-4.json").read_text())["approved"])

    def test_progress_repairs_continue_through_double_digits(self):
        rev = gate.revision(self.data)
        folder = local.REVIEW_STATE / local.REPO / str(self.pr)
        folder.mkdir(parents=True)
        self.previous_status = {}
        patches = patch.object(local, "patch_changes", side_effect=lambda _, r: r["head"])
        patches.start()
        self.addCleanup(patches.stop)
        for n in range(1, 12):
            old = str(n) * 40
            failed = dict(context=gate.context(self.pr, "review"), owner=1, state="failure")
            self.previous_status[old] = [failed, dict(failed, id=n, state="pending")]
            record = dict(rev, head=old, round=n, attempt=n, approved=False, gaps=["[P1] missing"],
                          causes=[dict(key=f"path-{n}", kind="proof")], analysis=f"Checked {n}")
            if n >= 6:
                record["progress_repair"] = True
            if n >= 4:
                record["owner_follow_up"] = "Verify previous repair"
            path = folder / f"round-{n}.json"
            local.save_round(path, record)
            if n < 5:
                continue
            packet = self.work / f"follow-{n}"
            opts = ("--owner-follow-up", "--reason", "Verify repair", "--packet", str(packet))
            local.save_round(path, dict(record, causes=[dict(key=f"path-{n-2}", kind="proof")]))
            with self.assertRaisesRegex(ValueError, "recurring"):
                self.command("plan", *opts)
            local.save_round(path, record)
            with patch.object(local, "patch_changes", return_value=b"unchanged"), self.assertRaisesRegex(ValueError, "changed PR diff"):
                self.command("plan", *opts)
            self.previous_status[old][1]["id"] += 1
            with self.assertRaisesRegex(ValueError, "failed owner"):
                self.command("plan", *opts)
            self.previous_status[old][1]["id"] = n
            earlier = self.previous_status["3" * 40][1]
            earlier["id"] = 97
            with self.assertRaisesRegex(ValueError, "failed owner"):
                self.command("plan", *opts)
            earlier["id"] = 3
            for tracked in range(6, n + 1):
                source = folder / f"round-{tracked}.json"
                original = json.loads(source.read_text())
                missing = dict(original)
                del missing["progress_repair"]
                local.save_round(source, missing)
                with patch.object(local, "review") as model, self.assertRaisesRegex(ValueError, "Missing tracked"):
                    self.command("review", *opts)
                model.assert_not_called()
                self.assertFalse(self.status)
                self.assertFalse(packet.exists())
                self.assertFalse((folder / f"round-{n+1}.json").exists())
                local.save_round(source, original)
            self.command("plan", *opts)
            self.assertIn("Checked 1", packet.read_text())
            self.assertIn(f"Checked {n}", packet.read_text())
            self.assertIn(f"round {n+1}", packet.read_text())
            if n == 5:
                code_path = local.REVIEW_STATE.parent / "flow/pilot.json"
                code_path.parent.mkdir()
                events = [dict(rev, kind="code", round=i, head=str(i)*40, result="blocked",
                               causes=[dict(kind="defect", key="lost-row")]) for i in range(3, 6)]
                code_path.write_text(json.dumps({str(self.pr): dict(events=events)}))
                with self.assertRaisesRegex(ValueError, "lost-row"):
                    self.command("review", *opts)
                code_path.unlink()
            verdict = dict(head=self.head, approved=True, analysis="Resolved", gaps=[], causes=[], notes=[],
                           coverage=[dict(case="folders/add", observation="Row visible"),
                                     dict(case="@release/folders", observation="Optimized build")])
            superseded = earlier if n == 6 else self.previous_status[old][1]
            def decide(*args, **kwargs):
                if n in (5, 6):
                    superseded["id"] += 1
                return verdict
            def cli(command, *, input, **kwargs):
                self.assertEqual(input, packet.read_text())
                command[command.index("--output-last-message") + 1].write_text(json.dumps(decide()))
            with patch.object(subprocess, "run", side_effect=cli) as process:
                if n in (5, 6):
                    with self.assertRaisesRegex(ValueError, "failed owner"):
                        self.command("review", *opts)
                    self.assertEqual(self.status[0]["state"], "failure")
                    superseded["id"] -= 1
                else:
                    self.command("review", *opts)
                    self.assertEqual(self.status[0]["description"], gate.review_stamp(local.REPO, self.pr, self.scope))
            process.assert_called_once()
            saved = json.loads((folder / f"round-{n+1}.json").read_text())
            self.assertTrue(saved["progress_repair"])
            self.assertEqual(saved["coverage"], verdict["coverage"])
            self.status.clear()

    def test_changed_intent_keeps_budget_but_not_old_findings(self):
        with local.review_history(self.pr) as (directory, _):
            old = dict(gate.revision(self.data), round=1, approved=False, attempt=6,
                       analysis="Prior evidence", gaps=["[P1] old finding"])
            local.save_round(directory / "round-1.json", old)
        self.data["title"] = "New purpose"
        explicit = self.work / "explicit"
        prev = self.work / "previous"
        prev.write_text(json.dumps(dict(approved=False, gaps=old["gaps"])))
        with patch.object(local, "review") as model, self.assertRaisesRegex(ValueError, "changed goal"):
            self.command("plan", "--packet", str(explicit), "--round", "2", "--previous-verdict", str(prev))
        model.assert_not_called()
        self.assertFalse(self.status)
        self.assertFalse(explicit.exists())
        self.render = Mock(return_value="Full review")
        packet = self.work / "different"
        self.command("plan", "--packet", str(packet))
        self.assertEqual(self.render.call_args.kwargs, dict(review_round=1, prior_gaps=()))
        self.assertEqual(packet.read_text(), "Full review")
        self.assertEqual(json.loads((directory / "round-1.json").read_text()), old)

    def test_owner_follow_up_requires_three_decisions_without_terminal(self):
        with local.review_history(self.pr) as (directory, _):
            for i in range(1, 4):
                local.save_round(directory / f"round-{i}.json",
                                 dict(gate.revision(self.data), round=i, attempt=i, approved=False, gaps=["missing path"]))
        packet = self.work / "manual"
        opts = ("--owner-follow-up", "--reason", "Verify missing path", "--packet", str(packet))
        first = directory / "round-1.json"
        record = first.read_bytes()
        first.unlink()
        with self.assertRaisesRegex(ValueError, "completed scope"):
            self.command("plan", *opts)
        first.write_bytes(record)
        with patch.object(local, "review") as reviewer, self.assertRaisesRegex(ValueError, "new head"):
            self.command("review", *opts)
        reviewer.assert_not_called()
        self.assertFalse(self.status)
        failed = dict(context=gate.context(self.pr, "review"), state="failure", owner=1, id=4)
        pending = dict(failed, state="pending", id=2)
        self.previous_status = {self.head: [failed, pending]}
        self.data["head"]["sha"] = self.head = "d"*40
        with self.assertRaisesRegex(ValueError, "failed owner"):
            self.command("plan", *opts)
        pending["id"] = 3
        self.command("plan", *opts)
        self.assertNotIn("carried code reviews", packet.read_text())
        self.authenticated = "2"
        with self.assertRaisesRegex(ValueError, "owner"):
            self.command("review", *opts)
        self.authenticated = "1"
        verdict = dict(head=self.head, approved=False, analysis="Still missing", gaps=["missing path"],
                       coverage=[], notes=[])
        with patch("sys.stdin", None), \
                patch.object(local, "review", return_value=verdict) as review, \
                self.assertRaisesRegex(ValueError, "did not approve"):
            self.command("review", *opts)
        review.assert_called_once()
        self.assertEqual(self.status[0]["state"], "failure")
        self.assertEqual(json.loads((directory / "round-4.json").read_text())["owner_follow_up"],
                         "Verify missing path")
        packet.unlink()
        with self.assertRaisesRegex(ValueError, "new head"):
            self.command("plan", *opts)

    def test_ordinary_fourth_review_requires_fresh_head_and_matching_blockers(self):
        with local.review_history(self.pr) as (directory, _):
            for n in range(1, 4):
                record = dict(gate.revision(self.data), round=n, attempt=n, approved=False, gaps=["[P1] missing"])
                record["head"] = str(n)*40
                local.save_round(directory / f"round-{n}.json", record)
        failed = dict(context=gate.context(self.pr, "review"), state="failure", owner=1, id=4)
        self.previous_status = {record["head"]: [failed, dict(failed, state="pending", id=3)]}
        packet = self.work / "repair"
        opts = ("--owner-follow-up", "--reason", "Verify fix", "--packet", str(packet))
        self.command("plan", *opts)
        fresh = self.head
        for head, change in [("1"*40, {}), ("2"*40, {}), ("3"*40, {}),
                             (fresh, dict(approved=True)), (fresh, dict(gaps=[])),
                             (fresh, dict(target="other")), (fresh, dict(intent="changed"))]:
            self.data["head"]["sha"] = self.head = head
            local.save_round(directory / "round-3.json", dict(record, **change))
            with self.subTest(head=head, change=change), patch.object(local, "review") as reviewer, \
                    self.assertRaisesRegex(ValueError, "recorded blocker"):
                self.command("review", *opts)
            reviewer.assert_not_called()
            self.assertFalse(self.status)
            self.assertFalse((directory / "round-4.json").exists())

    def carried_history(self):
        # Exercise the first full scope assessment after two code-only rounds.
        rev = gate.revision(self.data)
        row = dict(revisions=[rev], events=[
            dict(kind="carry", round=2, note="Two prior code reviews"),
            dict(kind="code", round=3, result="approved", note="Both fixes verified", **rev),
        ])
        ledger = local.REVIEW_STATE.parent / "flow" / "pilot.json"
        ledger.parent.mkdir()
        ledger.write_text(json.dumps({str(self.pr): row}))
        packet = self.work / "third"
        self.render = Mock(return_value="full packet")
        self.command("plan", "--packet", str(packet))
        self.assertEqual(self.render.call_args.kwargs["review_round"], 1)
        rejection = dict(head=self.head, approved=False, gaps=["[P1] missing path"], causes=[dict(key="path", kind="proof")], notes=[], coverage=[])
        with patch.object(local, "review", return_value=rejection), self.assertRaisesRegex(ValueError, "did not approve"):
            self.command("review", "--packet", str(packet))
        self.previous_status = {self.head: self.status}
        self.status = []
        self.data["head"]["sha"] = self.head = "d"*40
        self.data["base"]["sha"] = "e"*40
        directory = local.REVIEW_STATE / local.REPO / str(self.pr)
        self.assertEqual([p.name for p in directory.glob("round-*.json")], ["round-3.json"])
        return directory, ledger, row

    def test_carried_code_rounds_require_owner_and_never_grant_scope_credit(self):
        directory, _, row = self.carried_history()
        original = (directory / "round-3.json").read_bytes()
        packet = self.work / "fourth"
        opts = ("--owner-follow-up", "--reason", "Check repaired path", "--packet", str(packet))
        row["status"] = "active"
        self.log_decision(row, "dispute", 3, "path")
        with self.assertRaisesRegex(ValueError, "ask the user.*path"):
            self.command("plan", "--packet", str(packet))
        self.log_decision(row, "diagnosis", 3)
        self.command("plan", "--packet", str(packet))
        self.assertIn("Focused follow-up", packet.read_text())
        packet.unlink()
        self.command("plan", *opts)
        self.assertEqual(self.render.call_args.kwargs, dict(review_round=4, prior_gaps=("[P1] missing path",)))
        self.assertIn("carried code reviews", packet.read_text())
        self.assertNotIn(row["events"][0]["note"], packet.read_text())
        self.assertFalse(self.status)
        with patch.object(local, "exercise") as run, self.assertRaisesRegex(ValueError, "successful independent"):
            self.command("run", "--vm", "guest", "--record", str(self.work / "record"))
        run.assert_not_called()
        verdict = dict(head=self.head, approved=True, analysis="Checked path", gaps=[], notes=[],
                       coverage=[dict(case="folders/add", observation="Row appears"),
                                 dict(case="@release/folders", observation="Optimized build")])
        with patch("sys.stdin", None), \
                patch.object(local, "review", return_value=verdict) as review:
            self.command("review", *opts)
        review.assert_called_once()
        self.assertEqual(self.status[0]["description"],
                         gate.review_stamp(local.REPO, self.pr, dict(self.scope, **gate.revision(self.data))))
        self.assertEqual((directory / "round-3.json").read_bytes(), original)
        self.assertEqual({p.name for p in directory.glob("round-*.json")}, {"round-3.json", "round-4.json"})
        self.assertEqual(json.loads((directory / "round-4.json").read_text())["owner_follow_up"], "Check repaired path")

    def test_approved_preflight_can_share_the_carried_code_comparison(self):
        _, ledger, row = self.carried_history()
        carry, code = row["events"]
        preflight = dict(code, kind="preflight", note="Checked inputs")
        for i, events in enumerate(([carry, preflight, code], [carry, code, preflight])):
            ledger.write_text(json.dumps({str(self.pr): dict(row, events=events)}))
            packet = self.work / f"preflight-{i}"
            self.command("plan", "--owner-follow-up", "--reason", "Check path", "--packet", str(packet))
            self.assertIn("round 4", packet.read_text())
            self.assertEqual(self.render.call_args.kwargs["prior_gaps"], ("[P1] missing path",))
            self.assertFalse(self.status)

    def test_carried_rounds_refuse_unmatched_code_or_incomplete_scope_history(self):
        directory, ledger, row = self.carried_history()
        packet = self.work / "manual"
        opts = ("--owner-follow-up", "--reason", "Verify missing path", "--packet", str(packet))

        def refused():
            with self.assertRaises(ValueError):
                self.command("plan", *opts)
            self.assertFalse(packet.exists())
            self.assertFalse(self.status)

        carry, code = row["events"]
        preflight = dict(code, kind="preflight")
        for events in ([], [carry], [carry, code, code], [carry, code, preflight, preflight],
                       [carry, dict(preflight, head="other"), code], [carry, code, dict(preflight, result="blocked")],
                       [code, carry], [dict(carry, round=1), code], [dict(carry, note=" "), code],
                       [carry, dict(code, kind="preflight")], [carry, dict(code, result="blocked")],
                       [carry, dict(code, head="other")], [carry, dict(code, base="other")],
                       [carry, dict(code, target="other")], [carry, dict(code, intent="other")]):
            with self.subTest(events=events):
                ledger.write_text(json.dumps({str(self.pr): dict(row, events=events)}))
                refused()
        revision = row["revisions"][0]
        for revisions in ([], [dict(revision, head="other")], [dict(revision, base="other")],
                          [dict(revision, target="other")], [dict(revision, intent="other")]):
            with self.subTest(revisions=revisions):
                ledger.write_text(json.dumps({str(self.pr): dict(row, revisions=revisions)}))
                refused()
        ledger.write_text(json.dumps({str(self.pr): row}))
        for n in (1, 2):
            placeholder = directory / f"round-{n}.json"
            local.save_round(placeholder, dict(round=n, approved=False, gaps=["earlier"]))
            refused()
            placeholder.unlink()
        path = directory / "round-3.json"
        third = json.loads(path.read_bytes())
        for change in (dict(approved=True), dict(pending=True), dict(attempt=97), dict(gaps=[])):
            local.save_round(path, dict(third, **change))
            refused()
        local.save_round(path, third)
        with patch.dict(self.data, title="Other intent"):
            refused()
        with patch.dict(self.data["base"], ref="other"):
            refused()
        self.data["head"]["sha"] = self.head = third["head"]
        refused()

    def test_carried_rejection_must_remain_current_before_and_during_review(self):
        directory, _, row = self.carried_history()
        source = self.previous_status[row["revisions"][0]["head"]]
        packet = self.work / "manual"
        opts = ("--owner-follow-up", "--reason", "Verify missing path", "--packet", str(packet))
        self.command("plan", *opts)
        self.check_superseded_source(source, directory / "round-4.json", packet, opts)

    def check_superseded_source(self, source, destination, packet, opts):

        def supersede(value):
            source.insert(0, dict(source[0], id=42, state="pending"))
            return value

        render = self.render

        def replace_during_render(*args, **kwargs):
            return supersede(render(*args, **kwargs))

        with patch.object(self, "render", side_effect=replace_during_render) as packet_render, \
                patch.object(local, "review", side_effect=AssertionError("Stale source reached the reviewer")) as review, \
                self.assertRaisesRegex(ValueError, "failed owner"):
            self.command("review", *opts)
        packet_render.assert_called_once()
        review.assert_not_called()
        self.assertFalse(self.status)
        self.assertFalse(destination.exists())
        source.pop(0)
        verdict = dict(head=self.head, approved=True, analysis="Rechecked", gaps=[], notes=[],
                       coverage=[dict(case="folders/add", observation="Row appears"),
                                 dict(case="@release/folders", observation="Optimized build")])
        with patch("sys.stdin", None), \
                patch.object(local, "review", side_effect=lambda *a, **k: supersede(verdict)) as review, \
                self.assertRaisesRegex(ValueError, "failed owner"):
            self.command("review", *opts)
        review.assert_called_once()
        self.assertTrue(json.loads(destination.read_bytes())["approved"])
        self.assertEqual([s["state"] for s in self.status], ["failure", "pending"])

    def test_final_repair_after_carried_reviews_requires_both_failed_attempts(self):
        self.check_carried_repair(superseded=True)

    def test_final_repair_after_carried_reviews_can_publish(self):
        self.check_carried_repair(superseded=False)

    def check_carried_repair(self, superseded):
        directory, ledger, row = self.carried_history()
        third = row["revisions"][0]["head"]
        fourth = self.head
        row["events"].append(dict(kind="code", round=4, result="approved",
                                  note="Reviewed repair", **gate.revision(self.data)))
        ledger.write_text(json.dumps({str(self.pr): row}))
        local.save_round(directory / "round-4.json", dict(gate.revision(self.data), round=4, attempt=7,
                         approved=False, gaps=["[P1] missing repair"], owner_follow_up="Check the repair"))
        failed = dict(context=gate.context(self.pr, "review"), id=8, state="failure", owner=1)
        self.previous_status[fourth] = [failed, dict(failed, id=7, state="pending")]
        packet = self.work / "final"
        opts = ("--owner-follow-up", "--reason", "Verify final repair", "--packet", str(packet))
        for previous in (third, fourth):
            self.data["head"]["sha"] = self.head = previous
            with self.assertRaisesRegex(ValueError, "new head"):
                self.command("plan", *opts)
        self.data["head"]["sha"] = self.head = "f"*40
        for previous in (third, fourth):
            with patch.dict(self.previous_status[previous][0], owner=2), self.assertRaisesRegex(ValueError, "failed owner"):
                self.command("plan", *opts)
        self.command("plan", *opts)
        self.assertIn("round 5", packet.read_text())
        self.assertEqual(self.render.call_args.kwargs["prior_gaps"], ("[P1] missing repair",))
        self.assertFalse(self.status)
        destination = directory / "round-5.json"
        if superseded:
            self.check_superseded_source(self.previous_status[third], destination, packet, opts)
            return
        verdict = dict(head=self.head, approved=True, analysis="Verified final repair", gaps=[], notes=[],
                       coverage=[dict(case="folders/add", observation="Row appears"),
                                 dict(case="@release/folders", observation="Optimized build")])
        with patch("sys.stdin", None), \
                patch.object(local, "review", return_value=verdict) as review:
            self.command("review", *opts)
        review.assert_called_once()
        self.assertEqual([s["state"] for s in self.status], ["success", "pending"])
        self.assertEqual(json.loads(destination.read_bytes())["owner_follow_up"], "Verify final repair")
        packet.unlink()
        with self.assertRaisesRegex(ValueError, "No further|recorded blocker|tracked repair"):
            self.command("plan", *opts)

    def test_final_repair_requires_a_matching_rejection_without_terminal(self):
        self.check_final_repair(superseded=False)

    def test_final_repair_cannot_publish_after_source_is_superseded(self):
        self.check_final_repair(superseded=True)

    def check_final_repair(self, superseded):
        old = "d"*40
        fourth = dict(gate.revision(self.data), round=4, attempt=7, approved=False,
                      gaps=["missing path"], owner_follow_up="Check path")
        fourth["head"] = old
        with local.review_history(self.pr) as (directory, _):
            for n in range(1, 4):
                local.save_round(directory / f"round-{n}.json",
                                 dict(gate.revision(self.data), round=n, head=str(n)*40, attempt=n, approved=False, gaps=["path"]))
        path = directory / "round-4.json"
        failed = dict(context=gate.context(self.pr, "review"), id=8, state="failure", owner=1)
        pending = dict(failed, id=7, state="pending")
        self.previous_status = {old: [failed, pending], "3"*40: [failed, dict(pending, id=3)]}
        packet = self.work / "repair"
        opts = ("--owner-follow-up", "--reason", "Check repaired path", "--packet", str(packet))
        for change in (dict(approved=True), dict(pending=True), dict(owner_follow_up=" "),
                       dict(gaps=[]), dict(attempt=6), dict(target="other"), dict(intent="other")):
            local.save_round(path, dict(fourth, **change))
            with self.subTest(change=change), self.assertRaises(ValueError):
                self.command("plan", *opts)
            self.assertFalse(packet.exists())
        local.save_round(path, fourth)
        fresh = self.head
        for repeated in ("1"*40, "2"*40, "3"*40, old):
            self.data["head"]["sha"] = self.head = repeated
            with self.subTest(head=repeated), self.assertRaisesRegex(ValueError, "new head"):
                self.command("plan", *opts)
            self.assertFalse(packet.exists())
        self.data["head"]["sha"] = self.head = fresh
        for status in ([dict(failed, state="success"), pending], [failed], [failed, dict(pending, owner=2)],
                       [dict(pending, id=9), failed, pending]):
            self.previous_status[old] = status
            with self.assertRaises(ValueError):
                self.command("plan", *opts)
        self.previous_status[old] = [failed, pending]
        self.command("plan", "--packet", str(packet))
        self.assertIn("Focused follow-up", packet.read_text())
        packet.unlink()
        history = {p: p.read_bytes() for p in directory.glob("round-*.json")}
        self.render = Mock(return_value="review input")
        self.command("plan", *opts)
        self.assertEqual(self.render.call_args.kwargs, dict(review_round=5, prior_gaps=("missing path",)))
        self.assertIn("round 5", packet.read_text())
        self.assertFalse(self.status)
        self.assertFalse((directory / "round-5.json").exists())
        verdict = dict(head=self.head, approved=True, analysis="Fixed", gaps=[], notes=[],
                       coverage=[dict(case="folders/add", observation="Visible row"),
                                 dict(case="@release/folders", observation="Optimized build")])
        def decide(*args, **kwargs):
            if superseded:
                self.previous_status[old].insert(0, dict(pending, id=9))
            return verdict

        with patch("sys.stdin", None), \
                patch.object(local, "review", side_effect=decide) as review:
            if superseded:
                with self.assertRaisesRegex(ValueError, "failed owner"):
                    self.command("review", *opts)
                self.assertEqual([s["state"] for s in self.status], ["failure", "pending"])
            else:
                self.command("review", *opts)
        review.assert_called_once()
        if not superseded:
            self.assertEqual(self.status[0]["description"], gate.review_stamp(local.REPO, self.pr, self.scope))
        self.assertEqual({p: p.read_bytes() for p in history}, history)
        fifth = json.loads((directory / "round-5.json").read_text())
        self.assertTrue(fifth["approved"])
        self.assertEqual(fifth["owner_follow_up"], "Check repaired path")
        packet.unlink()
        self.data["head"]["sha"] = self.head = "e"*40
        for approved in (True, False):
            local.save_round(directory / "round-5.json", dict(fifth, approved=approved, gaps=[] if approved else ["path"]))
            with self.assertRaisesRegex(ValueError, "No further|recorded blocker|tracked repair"):
                self.command("plan", *opts)

    def test_sync_requires_advanced_base_and_identical_raw_changes(self):
        old = dict(self.scope, head="a"*40, base="d"*40, round=5, attempt=9, approved=True, gaps=[])
        tree = Mock()
        with self.assertRaisesRegex(ValueError, "prior independent"):
            local.sync_source(dict(old, target="other"), 6, dict(self.scope, target="other"), tree, [])
        tree.git.side_effect = lambda op, before, after: before
        tree.raw.side_effect = [b"old blob", b"changed blob"]
        with self.assertRaisesRegex(ValueError, "changes differ"):
            local.sync_source(old, 6, self.scope, tree, [])
        tree.git.side_effect = lambda *args: "other"
        with self.assertRaisesRegex(ValueError, "advanced target"):
            local.sync_source(old, 6, self.scope, tree, [])
        for change in (dict(approved=False), dict(override_sync=True), dict(intent="changed"),
                       dict(target="other"), dict(base=self.scope["base"]), dict(pending=True)):
            with self.assertRaisesRegex(ValueError, "prior independent"):
                local.sync_source(dict(old, **change), 6, self.scope, tree, [])

    def test_sync_checks_source_through_publication_and_keeps_history(self):
        old = dict(self.scope, head="a"*40, base="d"*40)
        with local.review_history(self.pr) as (directory, _):
            path = directory / "round-5.json"
            local.save_round(path, dict(old, round=5, attempt=9, approved=True, gaps=[]))
        original = path.read_bytes()
        status = dict(context=gate.context(self.pr, "review"), owner=1, state="success",
                      description=gate.review_stamp(local.REPO, self.pr, old))
        pending = dict(status, state="pending", id=9)
        packet = self.work / "sync"
        opts = ("--owner-sync", "--reason", "Check changed assertions", "--packet", str(packet))
        with patch.object(local, "sync_source", return_value=old):
            for change in (dict(owner=2), dict(state="failure"), dict(description="other")):
                self.previous_status = {old["head"]: [dict(status, **change), pending]}
                with self.assertRaisesRegex(ValueError, "matching independent"):
                    self.command("plan", *opts)
            self.previous_status = {old["head"]: [status, pending]}
            self.command("plan", *opts)
            self.assertFalse(self.status)
            def decide(*args, **kwargs):
                pending["id"] += 1
                return dict(head=self.head, approved=True, analysis="Checked", gaps=[], notes=[],
                            coverage=[dict(case="folders/add", observation="Visible row"),
                                      dict(case="@release/folders", observation="Optimized build")])
            with patch("sys.stdin", None), \
                    patch.object(local, "review", side_effect=decide), self.assertRaisesRegex(ValueError, "matching independent"):
                self.command("review", *opts)
        self.assertEqual(path.read_bytes(), original)
        self.assertTrue(json.loads((directory / "round-6.json").read_bytes())["owner_sync"])
        packet.unlink()
        self.assertEqual([s["state"] for s in self.status], ["failure", "pending"])
        with self.assertRaisesRegex(ValueError, "prior independent"):
            self.command("plan", *opts)

    def test_inactive_or_stale_turn_refuses_before_build(self):
        file = local.REVIEW_STATE.parent / "flow" / "pilot.json"
        file.parent.mkdir()
        self.post(self.pr, self.head, "review", "success", gate.review_stamp(local.REPO, self.pr, self.scope))
        for state in ("paused", "queued", "active"):
            rev = gate.revision(self.data)
            if state == "active":
                rev["intent"] = "changed"
            file.write_text(json.dumps({str(self.pr): dict(status=state, revisions=[rev])}))
            with patch.object(local, "exercise") as build, self.assertRaisesRegex(ValueError, "Claim"):
                self.command("run", "--vm", "guest", "--record", str(self.work / "record"))
            build.assert_not_called()

    def test_superseded_review_and_attempt_stop_staged_handoff(self):
        for stage in ("review", "run"):
            self.status = []
            self.post(self.pr, self.head, "review", "success", gate.review_stamp(local.REPO, self.pr, self.scope))
            def supersede(*args):
                self.post(self.pr, self.head, stage, "pending", "superseded")
                return "mac\n"
            with patch.object(local, "check_host"), patch.object(local, "build_suite"), \
                    patch.object(local, "package", return_value=(None, "a"*64)), \
                    patch("sys.stdin", Mock(isatty=lambda: False, readline=supersede)), patch.object(local, "host_probe") as probe, \
                    self.assertRaisesRegex(ValueError, "changed"):
                self.command("run", "--vm", "guest", "--record", str(self.work / "record"),
                             "--staged", str(self.work / stage))
            probe.assert_not_called()
            self.assertNotEqual(gate.latest(self.status, self.pr, "run")["state"], "success")

    def test_last_status_read_cannot_lose_and_reacquire_turn_or_publish_past_pause(self):
        import fcntl
        file = local.REVIEW_STATE.parent / "flow" / "pilot.json"
        file.parent.mkdir()
        for action in ("keep", "pause", "reclaim"):
            row = dict(status="active", revisions=[gate.revision(self.data)], events=[dict(kind="queue")])
            file.write_text(json.dumps({str(self.pr): row}))
            self.status = []
            def history(*args):
                if action != "keep":
                    row["status"] = "paused"
                    if action == "reclaim":
                        row["events"].append(dict(kind="queue"))
                        row["status"] = "active"
                    file.write_text(json.dumps({str(self.pr): row}))
                return self.status
            def publish(pr, head, stage, state, message):
                if state == "success":
                    with (file.parent / "lock").open("a") as lock, self.assertRaises(BlockingIOError):
                        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
                return self.post(pr, head, stage, state, message)
            def run():
                local.attempt(self.pr, self.scope, "run", None, lambda number: "complete")
            with patch.object(local, "publish", side_effect=publish), \
                    patch.object(gate, "gh", return_value=json.dumps(self.data)), \
                    patch.object(gate, "statuses", side_effect=history):
                if action == "keep":
                    run()
                    self.assertEqual(self.status[0]["state"], "success")
                else:
                    with self.assertRaisesRegex(ValueError, "Claim|turn changed"):
                        run()
                    self.assertEqual(self.status[0]["state"], "failure")
            with (file.parent / "lock").open("a") as released:
                fcntl.flock(released, fcntl.LOCK_EX | fcntl.LOCK_NB)

    def test_pausing_during_unstaged_execution_refuses_publication(self):
        path = self.work / "record"
        file = local.REVIEW_STATE.parent / "flow" / "pilot.json"
        file.parent.mkdir()
        row = dict(status="active", revisions=[gate.revision(self.data)])
        file.write_text(json.dumps({str(self.pr): row}))
        self.post(self.pr, self.head, "review", "success", gate.review_stamp(local.REPO, self.pr, self.scope))
        def pause(plan, vm, number):
            file.write_text(json.dumps({str(self.pr): dict(row, status="paused")}))
            return dict(head=self.head, attempt=number, results={"folders": dict(
                artifact="1"*64, mac=["add"], vm=["add"])})
        with patch.object(local, "exercise", side_effect=pause), self.assertRaisesRegex(ValueError, "Claim"):
            self.command("run", "--vm", "guest", "--record", str(path))
        self.assertEqual(self.status[0]["state"], "failure")
        self.assertFalse(path.exists())

    def test_code_round_cannot_approve_scope_or_reset_after_changes(self):
        file = local.REVIEW_STATE.parent / "flow" / "pilot.json"
        file.parent.mkdir()
        event = dict(gate.revision(self.data), kind="code", round=3, result="approved")
        file.write_text(json.dumps({str(self.pr): dict(events=[event])}))
        self.command("plan", "--packet", str(self.work / "same"))
        self.assertFalse(self.status)
        for changed in (dict(title="New goal"), dict(head=dict(sha="2"*40))):
            with patch.dict(self.data, changed), self.assertRaisesRegex(ValueError, "preceding completed"):
                self.command("plan", "--packet", str(self.work / "later"))

    def test_interrupted_round_and_failed_decision_storage(self):
        packet = self.work / "packet"
        self.command("plan", "--packet", str(packet))
        with patch.object(subprocess, "run", side_effect=TimeoutError):
            for _ in range(2):
                with self.assertRaises(TimeoutError):
                    self.command("review", "--packet", str(packet))
        with local.review_history(self.pr) as (directory, last):
            self.assertIsNone(last)

        def reject(command, **kwargs):
            command[command.index("--output-last-message") + 1].write_text(json.dumps(dict(
                head=self.head, approved=False, analysis="Missing case", gaps=["[P1] missing"], causes=[dict(key="missing", kind="proof")], notes=[], coverage=[])))

        save = local.save_round

        def fail_final(path, record):
            if not record.get("pending"):
                raise OSError("disk full")
            save(path, record)

        with patch.object(subprocess, "run", side_effect=reject), patch.object(local, "save_round", side_effect=fail_final):
            with self.assertRaisesRegex(OSError, "disk full"):
                self.command("review", "--packet", str(packet))
        pending = json.loads((directory / "round-1.json").read_text())
        self.assertTrue(pending["pending"])
        self.assertEqual(json.loads((directory / pending["recovery"] / "verdict.json").read_text())["gaps"],
                         ["[P1] missing"])
        self.assertEqual(json.loads(next(self.work.glob("packet.*.review.json")).read_text())["gaps"],
                         ["[P1] missing"])
        self.head = "e" * 40
        self.data["head"]["sha"] = self.head
        self.status.clear()
        with self.assertRaisesRegex(ValueError, "Interrupted review"):
            self.command("review", "--packet", str(packet))
        self.assertFalse(self.status)

    def test_newer_handoff_after_local_decision_replays_identical_packet(self):
        prior = dict(gate.revision(self.data), approved=False, gaps=["[P1] missing proof"])
        with local.review_history(self.pr) as (folder, _):
            local.save_round(folder / "round-1.json", dict(prior, round=1, attempt=5, analysis="First decision"))
        imported = dict(prior, head="a"*40, causes=[dict(key="missing-backup", kind="proof")])
        previous = self.work / "second"
        previous.write_text(json.dumps(imported))
        packet = self.work / "third"
        opts = ("--round", "3", "--previous-verdict", str(previous), "--packet", str(packet))
        self.command("plan", *opts)
        self.assertIn("First decision", packet.read_text())
        self.assertIn(gate.json_text(imported["causes"]), packet.read_text())
        with patch.object(local, "review", side_effect=TimeoutError) as model, self.assertRaises(TimeoutError):
            self.command("review", *opts)
        self.assertEqual(model.call_args.args[1], packet.read_text())
        with local.review_history(self.pr) as (_, saved):
            self.assertEqual(saved["round"], 2)
            self.assertEqual(saved["causes"], imported["causes"])
            self.assertNotIn("attempt", saved)
        retry = self.work / "retry"
        self.command("plan", "--packet", str(retry))
        self.assertEqual(packet.read_bytes(), retry.read_bytes())
        self.data["title"] = "New goal"
        changed = self.work / "changed"
        self.command("plan", "--packet", str(changed))
        self.assertNotIn("missing-backup", changed.read_text())
        self.assertNotIn("First decision", changed.read_text())

    def test_interrupted_handoff_binds_the_goal_and_carries_causes(self):
        self.render = lambda goal, *_, **kw: gate.json_text(kw)
        prev = self.work / "prior"
        rejected = dict(gate.revision(self.data), approved=False, gaps=["[P1] old proof"],
                        causes=[dict(key="backup", kind="proof")])
        packet = self.work / "second"
        opts = ("--round", "2", "--previous-verdict", str(prev), "--packet", str(packet))
        for change in (dict(target="next"), dict(intent="other"), dict(causes=[])):
            prev.write_text(json.dumps(dict(rejected, **change)))
            with self.assertRaises(ValueError):
                self.command("plan", *opts)
            self.assertFalse(packet.exists())
        prev.write_text(json.dumps(rejected))
        self.command("plan", *opts)
        self.assertIn("backup", packet.read_text())
        with patch.object(local, "review", side_effect=TimeoutError), self.assertRaises(TimeoutError):
            self.command("review", *opts)
        with local.review_history(self.pr) as (_, last):
            self.assertEqual(last["intent"], rejected["intent"])
            self.assertEqual(last["causes"], rejected["causes"])
            self.assertNotIn("attempt", last)
        retry = self.work / "retry"
        self.command("plan", "--packet", str(retry))
        self.assertEqual(packet.read_bytes(), retry.read_bytes())
        self.data["title"] = "Changed goal"
        changed = self.work / "changed"
        self.command("plan", "--packet", str(changed))
        self.assertEqual(json.loads(changed.read_text()), dict(review_round=1, prior_gaps=[]))

    def test_retry_preserves_imported_round_and_rejects_empty_findings(self):
        self.render = lambda goal, *_, **kw: gate.json_text(kw)
        prev = self.work / "prior"
        prev.write_text(json.dumps(dict(head="a" * 40, approved=False, gaps=["missing path"])))
        packet = self.work / "third"
        opts = ("--round", "3", "--previous-verdict", str(prev), "--packet", str(packet))
        self.command("plan", *opts)
        with patch.object(subprocess, "run", side_effect=subprocess.TimeoutExpired("codex", 1200)):
            with self.assertRaises(subprocess.TimeoutExpired):
                self.command("review", *opts)

        def blank(command, **kwargs):
            command[command.index("--output-last-message") + 1].write_text(json.dumps(dict(
                head=self.head, approved=False, analysis="Missing", gaps=["  "], notes=[], coverage=[])))

        with patch.object(subprocess, "run", side_effect=blank):
            with self.assertRaisesRegex(ValueError, "empty finding"):
                self.command("review", "--packet", str(packet))
        retry = self.work / "retry"
        self.command("plan", "--packet", str(retry))
        self.assertEqual(json.loads(retry.read_text()), dict(review_round=3, prior_gaps=["missing path"]))

    def test_truncated_utf8_verdict_retries_in_same_round(self):
        packet = self.work / "packet"
        self.command("plan", "--packet", str(packet))
        verdict = dict(head=self.head, approved=True, analysis="已核对", gaps=[], notes=[],
                       coverage=[dict(case="folders/add", observation="Visible row"),
                                 dict(case="@release/folders", observation="Optimized build")])
        raw = json.dumps(verdict, ensure_ascii=False).encode("utf-8")
        answers = iter([raw[:raw.index("已".encode("utf-8")) + 2], raw])

        def reviewer(command, **kwargs):
            command[command.index("--output-last-message") + 1].write_bytes(next(answers))

        with patch.object(subprocess, "run", side_effect=reviewer):
            with self.assertRaises(UnicodeDecodeError):
                self.command("review", "--packet", str(packet))
            self.assertEqual(self.status[0]["state"], "failure")
            self.command("review", "--packet", str(packet))
        self.assertEqual(self.status[0]["state"], "success")
        with local.review_history(self.pr) as (_, last):
            self.assertEqual(last["round"], 1)
            self.assertTrue(last["approved"])

    def test_replaced_review_output_preserves_decision_and_blocks_duplicate(self):
        packet = self.work / "packet"
        self.command("plan", "--packet", str(packet))
        raw = json.dumps(dict(head=self.head, approved=False, analysis="Missing case",
                              gaps=["[P1] missing observation"], causes=[dict(key="missing-observation", kind="proof")], notes=[], coverage=[]))
        destination = self.work / "packet.1.review.json"

        def replace(command, **kwargs):
            command[command.index("--output-last-message") + 1].write_text(raw)
            destination.unlink()
            destination.write_text("other process")

        with patch.object(subprocess, "run", side_effect=replace) as model:
            with self.assertRaisesRegex(ValueError, "output file was replaced"):
                self.command("review", "--packet", str(packet))
            self.assertEqual(destination.read_text(), "other process")
            self.assertEqual([s["state"] for s in self.status], ["failure", "pending"])
            with self.assertRaisesRegex(ValueError, "Interrupted review"):
                self.command("review", "--packet", str(packet))
            model.assert_called_once()
        record = next(local.REVIEW_STATE.rglob("round-1.json"))
        entry = json.loads(record.read_text())
        self.assertTrue(entry["pending"])
        self.assertEqual((record.parent / entry["recovery"] / "verdict.json").read_text(), raw)

    def test_interruption_after_answer_preserves_it_and_prevents_duplicate(self):
        packet = self.work / "packet"
        self.command("plan", "--packet", str(packet))
        raw = json.dumps(dict(head=self.head, approved=False, gaps=["missing"]))

        def interrupt(command, **kwargs):
            command[command.index("--output-last-message") + 1].write_text(raw)
            raise KeyboardInterrupt

        with patch.object(subprocess, "run", side_effect=interrupt), self.assertRaises(KeyboardInterrupt):
            self.command("review", "--packet", str(packet))
        with self.assertRaisesRegex(ValueError, "Interrupted review"):
            self.command("review", "--packet", str(packet))
        self.assertEqual(next(local.REVIEW_STATE.rglob("verdict.json")).read_text(), raw)
        self.assertEqual(self.status[0]["state"], "failure")

    def test_override_serializes_with_scope_review(self):
        with local.review_history(self.pr), self.assertRaisesRegex(ValueError, "active"):
            self.command("approve-override", "--verdict", "verdict", "--reason", "disputed")
        self.assertFalse(self.status)

    def test_explicit_follow_up_requires_previous_verdict(self):
        packet_path = self.work / "input-r2"
        prev = self.work / "prev.review.json"
        prev.write_text(json.dumps(dict(head=self.head, approved=False, analysis="Missing case",
                                        gaps=["missing resume assertion"], notes=[], coverage=[])), encoding="utf-8")
        # An explicit round cannot skip the evidence handoff.
        with patch.object(subprocess, "run") as proc, self.assertRaisesRegex(ValueError, "--previous-verdict"):
            self.command("review", "--round", "4", "--packet", str(packet_path))
        proc.assert_not_called()
        self.assertFalse(self.status)
        # Round 1 cannot accept --previous-verdict.
        with self.assertRaisesRegex(ValueError, "round 2 or later"):
            self.command("plan", "--round", "1", "--previous-verdict", str(prev), "--packet", str(packet_path))
        # Rounds 2 and 3 require --previous-verdict before creating a packet or calling Codex.
        for follow_round in ("2", "3"):
            with patch.object(subprocess, "run") as proc, self.assertRaisesRegex(ValueError, "--previous-verdict"):
                self.command("plan", "--round", follow_round, "--packet", str(packet_path))
            proc.assert_not_called()
            self.assertFalse(packet_path.exists())
        # Empty, non-string, or non-rejected prior verdicts are rejected before creating a packet or calling Codex.
        for payload, pattern in (
            (dict(head=self.head, approved=False, gaps=[]), "non-empty blocking gap"),
            (dict(head=self.head, approved=False, gaps=[""]), "non-empty blocking gap"),
            (dict(head=self.head, approved=False, gaps=[123]), "non-empty blocking gap"),
            (dict(head=self.head, approved=False, gaps=["ok", 456]), "non-empty blocking gap"),
            (dict(gaps=["missing resume assertion"]), "rejected review JSON"),
            (dict(head=self.head, approved=True, gaps=["missing resume assertion"]), "rejected review JSON"),
        ):
            bad_prev = self.work / "bad-prev.review.json"
            bad_prev.write_text(json.dumps(payload), encoding="utf-8")
            with patch.object(subprocess, "run") as proc, self.assertRaisesRegex(ValueError, pattern):
                self.command("plan", "--round", "2", "--previous-verdict", str(bad_prev), "--packet", str(packet_path))
            proc.assert_not_called()
            self.assertFalse(packet_path.exists())
        # Round 2 forwards prior gaps to packet renderer.
        seen = {}

        def capture(goal, *_, review_round=1, prior_gaps=()):
            seen["round"] = review_round
            seen["gaps"] = prior_gaps
            return goal + "\nround=" + str(review_round)

        self.render = capture
        self.command("plan", "--round", "2", "--previous-verdict", str(prev), "--packet", str(packet_path))
        self.assertEqual(seen, {"round": 2, "gaps": ("missing resume assertion",)})
        # End-to-end round-1 rejection -> saved verdict -> round-2 review command with narrowed packet and mismatch refusal.
        self.render = lambda goal, *_, review_round=1, prior_gaps=(): (
            f"{goal}\nFollow-up round {review_round}\nPrior blocking gaps: {gate.json_text(list(prior_gaps))}"
        )
        p1 = self.work / "r1-packet"
        self.command("plan", "--packet", str(p1))
        r1_verdict = json.dumps(dict(head=self.head, approved=False, analysis="Missing case",
                                     gaps=["[P1] missing resume assertion"], causes=[dict(key="resume", kind="proof")], notes=["[P2] extra spelling"], coverage=[]))
        r2_verdict = json.dumps(dict(head=self.head, approved=True, analysis="Fixed", gaps=[],
                                     notes=["[P2] Optional extra check"],
                                     coverage=[dict(case="folders/add", observation="Row appears"),
                                               dict(case="@release/folders", observation="swiftc -O")]))
        received = []

        def run_codex(command, *, input, **kwargs):
            received.append(input)
            command[command.index("--output-last-message") + 1].write_text(r1_verdict if len(received) == 1 else r2_verdict)

        with patch.object(subprocess, "run", side_effect=run_codex):
            with self.assertRaisesRegex(ValueError, "did not approve"):
                self.command("review", "--packet", str(p1))
            saved = sorted(self.work.glob("r1-packet.*.review.json"))[-1]
            self.assertTrue(saved.is_file())
            p2 = self.work / "r2-packet"
            self.command("plan", "--round", "2", "--previous-verdict", str(saved), "--packet", str(p2))
            p2_bytes = p2.read_bytes()
            p2.write_bytes(p2_bytes + b"\ntampered")
            with self.assertRaisesRegex(ValueError, "exact packet"):
                self.command("review", "--round", "2", "--previous-verdict", str(saved), "--packet", str(p2))
            self.assertEqual(len(received), 1)
            p2.write_bytes(p2_bytes)
            self.command("review", "--round", "2", "--previous-verdict", str(saved), "--packet", str(p2))
        self.assertEqual(len(received), 2)
        self.assertIn("Follow-up round 2", received[1])
        self.assertIn("[P1] missing resume assertion", received[1])
        self.assertNotIn("extra spelling", received[1])
        self.assertEqual(self.status[0]["state"], "success")
        # After 2 failed owner reviews plus unrelated failures (foreign owner / other PR), the 3rd legitimate review still succeeds.
        self.status.clear()
        self.post(self.pr, self.head, "review", "failure", "Incomplete review")
        self.post(self.pr, self.head, "review", "failure", "Incomplete review")
        self.status.insert(0, dict(context=gate.context(self.pr, "review"), id=901,
                                   state="failure", owner=2, description="Foreign failure"))
        self.status.insert(0, dict(context=gate.context(self.pr + 1, "review"), id=902,
                                   state="failure", owner=1, description="Other PR failure"))
        p3_ok = self.work / "r3-allowed-packet"
        self.command("plan", "--round", "3", "--previous-verdict", str(saved), "--packet", str(p3_ok))
        third_calls = []

        def run_third(command, *, input, **kwargs):
            third_calls.append(input)
            command[command.index("--output-last-message") + 1].write_text(r2_verdict)

        with patch.object(subprocess, "run", side_effect=run_third):
            self.command("review", "--round", "3", "--previous-verdict", str(saved), "--packet", str(p3_ok))
        self.assertEqual(len(third_calls), 1)
        self.assertEqual(self.status[0]["state"], "success")

    def test_no_verdict_failures_do_not_consume_review_rounds(self):
        packet = self.work / "first-packet"
        self.command("plan", "--packet", str(packet))
        for _ in range(10):
            self.post(self.pr, self.head, "review", "failure", "Incomplete review")
        with patch.object(local, "review", side_effect=subprocess.TimeoutExpired("review", 1)) as reviewer, \
                self.assertRaises(subprocess.TimeoutExpired):
            self.command("review", "--packet", str(packet))
        reviewer.assert_called_once()
        self.assertEqual(reviewer.call_args.kwargs["review_round"], 1)
        with local.review_history(self.pr) as (_, last):
            self.assertIsNone(last)

    def test_owner_override_requires_prior_failure_and_valid_verdict_and_still_requires_run(self):
        verdict = self.work / "rejected.json"
        verdict.write_text(json.dumps(dict(head=self.head, approved=False, analysis="Disputed",
                                           gaps=["speculative corner case"], notes=[], coverage=[])), encoding="utf-8")
        # Cannot override before any failed review attempt on this head.
        with self.assertRaisesRegex(ValueError, "prior failed review"):
            self.command("approve-override", "--verdict", str(verdict), "--reason", "Disputed nitpick after round 3")
        self.assertFalse(self.status)
        # Cannot override when the latest failed review belongs to a different account.
        self.status.insert(0, dict(context=gate.context(self.pr, "review"), id=99,
                                   state="failure", owner=2, description="Incomplete review"))
        with self.assertRaisesRegex(ValueError, "prior failed review"):
            self.command("approve-override", "--verdict", str(verdict), "--reason", "Other owner failed")
        self.assertEqual(len(self.status), 1)
        # Record a prior failed review attempt by owner.
        self.post(self.pr, self.head, "review", "failure", "Incomplete review")
        # Reject empty reason, mismatched head, approved verdict, or rejected verdict with no substantive gaps.
        for bad_verdict, reason, msg in [
            (dict(head="d" * 40, approved=False, gaps=["x"]), "reason", "exact head"),
            (dict(head=self.head, approved=True, gaps=[]), "reason", "rejected review"),
            (dict(head=self.head, approved=False, gaps=[]), "reason", "rejected review"),
            (dict(head=self.head, approved=False, gaps=["   "]), "reason", "rejected review"),
            (dict(head=self.head, approved=False, gaps=["disputed", 123]), "reason", "rejected review"),
            (dict(head=self.head, approved=False, gaps=["x"]), "   ", "non-empty reason"),
        ]:
            bad_path = self.work / "bad.json"
            bad_path.write_text(json.dumps(bad_verdict), encoding="utf-8")
            with self.assertRaisesRegex(ValueError, msg):
                self.command("approve-override", "--verdict", str(bad_path), "--reason", reason)
        # Non-owner cannot override.
        self.authenticated = "2"
        with self.assertRaisesRegex(ValueError, "owner"):
            self.command("approve-override", "--verdict", str(verdict), "--reason", "Reviewed manually")
        self.authenticated = "1"
        # Valid owner override publishes distinct Owner-approved prefix + exact plan digest and unlocks run.
        self.command("approve-override", "--verdict", str(verdict), "--reason", "Reviewed manually after 3 rounds")
        self.assertEqual(self.status[0]["state"], "success")
        expected_desc = "Owner-approved " + gate.digest([local.REPO, self.pr, self.scope])
        self.assertEqual(self.status[0]["description"], expected_desc)
        self.assertNotEqual(self.status[0]["description"], gate.review_stamp(local.REPO, self.pr, self.scope))
        # Product suite still requires Mac and VM run evidence.
        with self.assertRaisesRegex(ValueError, "Expected one Mac and VM acceptance record"):
            gate.verify(self.scope, local.REPO, self.pr, 1, self.status, DATED)
        record_path = self.work / "record"
        with patch.object(local, "exercise", side_effect=lambda plan, vm, number: dict(
                head=self.head, attempt=number,
                results={"folders": dict(artifact="1" * 64, mac=["add"], vm=["add"])})):
            self.command("run", "--vm", "guest", "--record", str(record_path))
        self.assertIn("verified", gate.verify(self.scope, local.REPO, self.pr, 1, self.status,
                                              DATED + record_path.read_text()))


    def test_snapshot_is_advisory_and_never_replaces_a_review(self):
        path = self.work / "snapshot"
        self.command("plan", "--snapshot", str(path))
        snap = json.loads(path.read_text())
        self.assertFalse(snap["scope_approved"])
        self.assertEqual(snap["suites"], ["folders"])
        self.assertEqual(snap["head"], self.head)
        with self.assertRaises(FileExistsError):
            self.command("plan", "--snapshot", str(path))
        with self.assertRaisesRegex(ValueError, "scope review"):
            self.command("run", "--vm", "guest", "--record", str(self.work / "record"),
                         "--staged", str(path))
        self.assertFalse(self.status)

    def test_staged_handoff_stops_on_changed_head_and_preserves_private_progress(self):
        self.post(self.pr, self.head, "review", "success", gate.review_stamp(local.REPO, self.pr, self.scope))
        journal = self.work / "journal"
        record = self.work / "record"

        def changed(plan, vm, number, check, event, **kwargs):
            self.data = dict(self.data, head={"sha": "d" * 40})
            check()

        with patch.object(local, "staged", side_effect=changed), self.assertRaisesRegex(ValueError, "comparison"):
            self.command("run", "--vm", "private-guest", "--record", str(record), "--staged", str(journal))
        self.assertFalse(record.exists())
        self.assertEqual(self.status[0]["state"], "failure")
        self.assertNotIn("private-guest", journal.read_text())
        events = [json.loads(line) for line in journal.read_text().splitlines()]
        self.assertEqual([e["phase"] for e in events], ["reviewed", "stopped"])
        self.assertEqual(events[-1]["attempt"], 2)

    def test_journal_interruption_after_success_preserves_record(self):
        self.post(self.pr, self.head, "review", "success", gate.review_stamp(local.REPO, self.pr, self.scope))
        record = self.work / "record"
        result = dict(head=self.head, attempt=2, results={"folders": dict(artifact="1" * 64, mac=["add"], vm=["add"])})
        encode = gate.json_text

        def interrupted(value):
            if isinstance(value, dict) and value.get("phase") == "published":
                raise KeyboardInterrupt()
            return encode(value)

        with patch.object(local, "staged", return_value=result), patch.object(gate, "json_text", interrupted), \
                self.assertRaises(KeyboardInterrupt):
            self.command("run", "--vm", "guest", "--record", str(record), "--staged", str(self.work / "journal"))
        self.assertIn("verified", gate.verify(self.scope, local.REPO, self.pr, 1, self.status, DATED + record.read_text()))

    def test_uncertain_publication_survives_interruption_writing_stopped(self):
        self.post(self.pr, self.head, "review", "success", gate.review_stamp(local.REPO, self.pr, self.scope))
        record = self.work / "record"
        result = dict(head=self.head, attempt=2, results={"folders": dict(artifact="1" * 64, mac=["add"], vm=["add"])})
        encode = gate.json_text
        self.raises = True

        def interrupted(value):
            if isinstance(value, dict) and value.get("phase") == "stopped":
                raise KeyboardInterrupt()
            return encode(value)

        with patch.object(local, "staged", return_value=result), patch.object(gate, "json_text", interrupted), \
                self.assertRaises(KeyboardInterrupt):
            self.command("run", "--vm", "guest", "--record", str(record), "--staged", str(self.work / "journal"))
        self.assertEqual(self.status[0]["state"], "pending")
        self.assertEqual(record.read_text(), gate.PREFIX + encode(result) + " -->\n")

    def test_staged_result_publishes_only_after_both_lanes(self):
        self.post(self.pr, self.head, "review", "success", gate.review_stamp(local.REPO, self.pr, self.scope))
        journal = self.work / "journal"
        record = self.work / "record"

        def complete(plan, vm, number, check, event, **kwargs):
            check()
            return dict(head=self.head, attempt=number,
                        results={"folders": dict(artifact="1" * 64, mac=["add"], vm=["add"])})

        with patch.object(local, "staged", side_effect=complete):
            self.command("run", "--vm", "guest", "--record", str(record), "--staged", str(journal))
        self.assertEqual(json.loads(journal.read_text().splitlines()[-1])["phase"], "published")
        self.assertIn("verified", gate.verify(self.scope, local.REPO, self.pr, 1, self.status, DATED + record.read_text()))

    def staged_guests(self, replies, leases, readiness, probes, *, pinned=None):
        self.guests = [dict(guest="macOS", state="running", id=pinned or "11111111-1111-4111-8111-cccccccccccc")]
        self.scope["suites"]["other"] = ["add"]
        self.status.clear()
        self.post(self.pr, self.head, "review", "success", gate.review_stamp(local.REPO, self.pr, self.scope))
        directory = Path(tempfile.mkdtemp(dir=self.work))
        self.journal, self.receipt = directory / "journal", directory / "record"

        def package(products, work):
            archive = work / "probe.zip"
            with zipfile.ZipFile(archive, "w") as output:
                output.writestr("Acceptance", work.name)
            return archive, local.archive_digest(archive), "Acceptance", "Acceptance"

        with patch.object(local, "check_host"), patch.object(local, "build_suite") as self.build, \
                patch.object(local, "package", side_effect=package), patch("sys.stdin", io.StringIO(replies)), \
                patch.object(local, "lease_ready", side_effect=leases) as self.leases, \
                patch.object(local, "preflight", side_effect=readiness) as self.ready, \
                patch.object(local, "host_probe", return_value="CASE add\n") as self.mac, \
                patch.object(local, "guest_probe", side_effect=probes) as self.vm:
            self.command("run", "--record", str(self.receipt), "--staged", str(self.journal),
                         "--leases", *(["--vm", pinned] if pinned else []))

    def test_deferred_guest_rechecks_lease_and_environment_without_repeating_mac(self):
        first, second, live = ("11111111-1111-4111-8111-" + c * 12 for c in "abc")
        self.staged_guests(f"mac\nvm {first}\nvm {second}\nvm {live.upper()}\n",
                           [True, True, False, True, True, True],
                           [True, True, subprocess.CalledProcessError(1, "offline"), True, True],
                           ["CASE add\n", "CASE add\n"])
        self.assertEqual((self.build.call_count, self.mac.call_count), (2, 2))
        self.assertEqual([c.args[0] for c in self.leases.call_args_list],
                         ["screen", "screen", "vm:" + first, "vm:" + second, "vm:" + live, "vm:" + live])
        self.assertEqual([c.args[0] for c in self.ready.call_args_list], [None, None, second, live, live])
        self.assertEqual([c.args[1] for c in self.vm.call_args_list], [live, live])
        for mac, vm in zip(self.mac.call_args_list, self.vm.call_args_list):
            self.assertEqual(mac.args[0], vm.args[0])
        journal, receipt = self.journal.read_text(), self.receipt.read_text()
        self.assertFalse(any(guest in (journal + receipt).lower() for guest in (first, second, live)))
        waits = [e for e in map(json.loads, journal.splitlines()) if e["phase"] == "waiting"]
        self.assertEqual([e["select_vm"] for e in waits], [False, True, True, True])
        self.assertEqual([e["state"] for e in self.status], ["success", "pending", "success"])
        self.assertIn("verified", gate.verify(self.scope, local.REPO, self.pr, 1, self.status, DATED + receipt))

    def test_pinned_guest_still_accepts_the_original_handoff(self):
        guest = "11111111-1111-4111-8111-AAAAAAAAAAAA"
        self.staged_guests("mac\nvm\n", [True] * 4, [True] * 4, ["CASE add\n"] * 2, pinned=guest)
        self.assertEqual([c.args[1] for c in self.vm.call_args_list], [guest.lower()] * 2)
        self.assertTrue(self.receipt.is_file())

    def test_guest_selection_cannot_change_a_pinned_target_or_mix_vm_observations(self):
        one, two = "11111111-1111-4111-8111-111111111111", "22222222-2222-4222-8222-222222222222"
        for pinned, messages, readiness, probes in [
                (None, "", [], []), (None, "vm\n", [], []), (None, "vm bad\n", [], []),
                (one, f"vm {two}\n", [], []),
                (None, f"vm {one}\nvm {two}\n", [True], [local.TransferInterrupted()]),
                (None, f"vm {one}\nvm {two}\n", [True, False], ["CASE add\n"])]:
            with self.subTest(messages=messages, readiness=readiness):
                with self.assertRaisesRegex(ValueError, "handoff cancelled"):
                    self.staged_guests("mac\n" + messages, [True] * 5, [True, True, *readiness], probes,
                                       pinned=pinned)
                self.assertEqual([c.args[1] for c in self.vm.call_args_list], [one] * len(probes))
                self.assertEqual(self.status[0]["state"], "failure")
                self.assertFalse(self.receipt.exists())

    def test_deferred_guest_requires_staging_and_lease_checks(self):
        self.post(self.pr, self.head, "review", "success", gate.review_stamp(local.REPO, self.pr, self.scope))
        for options in [("--staged", str(self.work / "journal")), ("--leases",)]:
            with self.subTest(options=options), patch("sys.stderr"), self.assertRaises(SystemExit):
                self.command("run", "--record", str(self.work / "record"), *options)
        self.assertEqual(len(self.status), 1)

    def test_deleted_or_unavailable_guest_fails_before_pending_and_build(self):
        self.post(self.pr, self.head, "review", "success", gate.review_stamp(local.REPO, self.pr, self.scope))
        record, journal = self.work / "record", self.work / "journal"
        guest = dict(guest="macOS", state="running", id="11111111-1111-4111-8111-aaaaaaaaaaaa")
        for guests, options in [
                ([], []), ([dict(guest, state="stopped"), dict(guest, guest="Linux")], []),
                ([guest], ["--vm", "22222222-2222-4222-8222-222222222222"])]:
            self.guests = guests
            with self.subTest(guests=guests), patch.object(local, "staged") as stage, \
                    self.assertRaisesRegex(ValueError, "VMPal"):
                self.command("run", "--record", str(record), "--staged", str(journal), "--leases", *options)
            stage.assert_not_called()
            self.assertEqual(len(self.status), 1)
            self.assertFalse(record.exists() or journal.exists())


class Staging(unittest.TestCase):
    def exercise(self, *, guest="CASE case\n", messages=None):
        self.events = []
        plan = dict(head="a" * 40, suites={"one": ["case"], "two": ["case"]})

        def package(products, work):
            archive = work / "probe.zip"
            with zipfile.ZipFile(archive, "w") as output:
                output.writestr("Acceptance", "probe")
            return archive, local.archive_digest(archive), "Acceptance", "Acceptance"

        expected = [("mac", None), ("vm", None), ("vm", "one"), ("vm", "two")]
        replies = []
        confirmed = []

        def event(phase, **detail):
            lane, suite = detail.get("lane"), detail.get("suite")
            if phase == "waiting":
                self.assertEqual((lane, suite), expected[len(confirmed)])
                self.assertFalse(replies)
                replies.append(lane + "\n" if messages is None else messages)
            if phase == "confirmed":
                self.assertEqual(self.events[-1], ("waiting", lane, suite))
                self.assertFalse(replies)
                confirmed.append((lane, suite))
            self.events.append((phase, lane, suite))

        def read_reply():
            self.assertEqual(self.events[-1][0], "waiting")
            self.assertEqual(len(replies), 1)
            return replies.pop()

        def probe(lane, work):
            suite = work.name
            count = 1 if lane == "mac" else (3 if suite == "one" else 4)
            self.assertEqual(confirmed, expected[:count])
            self.assertFalse(replies)
            return "CASE case\n" if lane == "mac" else guest

        with patch.object(local, "check_host"), patch.object(local, "build_suite") as build, \
                patch.object(local, "package", side_effect=package), patch("sys.stdin", Mock(isatty=lambda: False, readline=read_reply)), \
                patch.object(local, "lease_ready", side_effect=[True, True, False, True, True, True]) as leases, \
                patch.object(local, "preflight", side_effect=[True, True, True, False, True]) as ready, \
                patch.object(local, "host_probe", side_effect=lambda b, w, **kw: probe("mac", w)) as host, \
                patch.object(local, "guest_probe", side_effect=lambda b, vm, **kw: probe("vm", b[0].parent)) as remote, patch("builtins.print"):
            check = Mock()
            evidence = local.staged(plan, "guest", 3, check, event, leases=True)
            self.assertEqual([x.args[0] for x in leases.call_args_list], ["screen"] * 2 + ["vm:guest"] * 4)
            self.assertEqual([x.args[0] for x in ready.call_args_list], [None, None, "guest", "guest", "guest"])
            self.assertEqual(check.call_count, 4)
            self.assertEqual((build.call_count, host.call_count, remote.call_count), (2, 2, 2))
            for call in host.call_args_list + remote.call_args_list:
                self.assertTrue(call.kwargs["isolated"])
                self.assertFalse(call.args[0][0].exists())
            gate.validate(plan, evidence)

    def test_renewal_after_unpack_rechecks_the_console_before_launch(self):
        plan = dict(head="a" * 40, suites={"one": ["case"]})
        events = []

        def package(products, work):
            archive = work / "probe.zip"
            with zipfile.ZipFile(archive, "w") as output:
                output.writestr("Acceptance", "probe")
            return archive, local.archive_digest(archive), "Acceptance", "Acceptance"

        def host(bundle, work, *, isolated, before_launch):
            before_launch()
            events.append("launched")
            return "CASE case\n"

        with patch.object(local, "check_host"), patch.object(local, "build_suite"), \
                patch.object(local, "package", side_effect=package), patch("builtins.print"), \
                patch("sys.stdin", io.StringIO("mac\nmac\nmac\nvm\n")), \
                patch.object(local, "lease_ready", side_effect=[True, False, True, True, True]), \
                patch.object(local, "preflight", side_effect=[True, False, True, True]), \
                patch.object(local, "host_probe", side_effect=host), \
                patch.object(local, "guest_probe", return_value="CASE case\n"):
            local.staged(plan, "guest", 3, Mock(), lambda phase, **kw: events.append(phase), leases=True)
        self.assertLess(events.index("lease-blocked"), events.index("environment-blocked"))
        self.assertLess(events.index("environment-blocked"), events.index("launched"))
        self.assertEqual(events[events.index("launched") - 1], "probing")

    def test_resource_and_environment_recovery_do_not_repeat_passed_suites(self):
        self.exercise()
        self.assertEqual([e[0] for e in self.events[:3]], ["building", "building", "waiting"])
        self.assertIn(("lease-blocked", "vm", "one"), self.events)
        self.assertIn(("environment-blocked", "vm", "two"), self.events)
        self.assertEqual([e[1:] for e in self.events if e[0] == "passed"],
                         [("mac", "one"), ("mac", "two"), ("vm", "one"), ("vm", "two")])

    def test_interrupted_vm_copy_rechecks_before_retrying_only_that_suite(self):
        plan = dict(head="a"*40, suites={"one": ["case"]})
        def package(products, work):
            archive = work / "probe.zip"
            with zipfile.ZipFile(archive, "w") as output:
                output.writestr("Acceptance", "probe")
            return archive, local.archive_digest(archive), "Acceptance", "Acceptance"
        check = Mock()
        with patch.object(local, "check_host"), patch.object(local, "build_suite") as build, \
                patch.object(local, "package", side_effect=package), patch("builtins.print"), \
                patch("sys.stdin", io.StringIO("mac\nvm\nvm\n")), \
                patch.object(local, "preflight", return_value=True) as ready, \
                patch.object(local, "host_probe", return_value="CASE case\n") as host, \
                patch.object(local, "guest_probe", side_effect=[local.TransferInterrupted(), "CASE case\n"]) as vm:
            gate.validate(plan, local.staged(plan, "guest", 1, check, Mock()))
        self.assertEqual((check.call_count, ready.call_count, build.call_count, host.call_count, vm.call_count),
                         (3, 3, 1, 1, 2))
        self.assertEqual(vm.call_args_list[0], vm.call_args_list[1])

    def test_staged_rejects_terminal_before_build(self):
        with patch("sys.stdin", Mock(isatty=lambda: True)), patch.object(local, "build_suite") as build, \
                self.assertRaisesRegex(ValueError, "handoff pipe"):
            local.staged({}, "guest", 1, Mock(), Mock())
        build.assert_not_called()

    def test_assertion_failure_and_cancel_never_resume(self):
        with self.assertRaisesRegex(ValueError, "Incorrect observations"):
            self.exercise(guest="CASE other\n")
        self.assertEqual(self.events[-1], ("probing", "vm", "one"))
        for messages in ("", "mac", "vm\n"):
            with self.subTest(messages=messages), self.assertRaisesRegex(ValueError, "cancelled"):
                self.exercise(messages=messages)
            self.assertEqual([e[0] for e in self.events], ["building", "building", "waiting"])

    @unittest.skipUnless(os.uname().sysname == "Darwin", "macOS plist tools")
    def test_console_lock_user_and_disk_preflight(self):
        prefix = """sysctl() { echo 1; }
stat() { echo 4711; }
id() { echo 4711; }
ioreg() { cat "$INPUT"; }
df() { echo "block 0 0 $FREE"; }
"""
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "console.plist"
            for lock, uid, free, code in [(True, 4711, 300, 15), (False, 4711, 300, 0),
                                          (None, 4711, 300, 0), (None, 4712, 300, 18),
                                          (False, 4711, 1, 17)]:
                row = dict(kCGSSessionUserIDKey=uid, kCGSSessionOnConsoleKey=True, kCGSessionLoginDoneKey=True)
                if lock is not None:
                    row["CGSSessionScreenIsLocked"] = lock
                path.write_bytes(plistlib.dumps(dict(IOConsoleUsers=[row])))
                result = subprocess.run(["/bin/bash", "-euo", "pipefail", "-c", prefix + local.PREFLIGHT,
                                         "check", "1", tmp, "200"], capture_output=True, text=True,
                                        env=dict(os.environ, INPUT=str(path), FREE=str(free)))
                self.assertEqual(result.returncode, code, result.stderr)
                self.assertEqual(result.stdout.strip(), "ready" if not code else "")

    def test_expired_or_foreign_lease_is_not_ready(self):
        with patch.dict(os.environ, CODEX_THREAD_ID="me", clear=True), patch.object(local, "output") as status, \
                patch.object(local.time, "time", return_value=500):
            for who, expires, expected in [("other", 5000, False), ("me", 510, False), ("me", 5000, True)]:
                status.return_value = json.dumps({"screen": {"holder": dict(session_id=who, expires_at=expires)}})
                self.assertEqual(local.lease_ready("screen"), expected)


class PairedProbes(unittest.TestCase):
    """Substitute just the platform commands, including their failure exits."""

    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.work = Path(temp.name)
        env = patch.dict(os.environ, DUO_ACCEPTANCE_BUILD_ROOT="")
        env.start()
        self.addCleanup(env.stop)
        self.folder = self.work / "products"
        self.folder.mkdir()
        self.binary = self.folder / "Acceptance"
        self.binary.write_text('#!/bin/bash\nset -eu\n'
                               'if [[ "$PWD" == */probe ]]; then\n'
                               '    touch "$OBSERVED"\n'
                               '    test -f .verified && echo "CASE guest"\n'
                               '    if [[ "$FAIL" == launch ]]; then exit 7; fi\n'
                               'else\n'
                               '    test -f "$0" && echo "CASE host"\n'
                               'fi\n')
        self.binary.chmod(0o700)
        self.transfer = self.work / "guest"
        self.observed = self.work / "executed"
        self.calls = []
        self.fail = ""
        self.guest = "/private/tmp/DuoProbe." + "a" * 32
        self.vm_flag = "1"
        self.real_run = subprocess.run
        self.real_output = local.output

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
                    for file in src.rglob("*"):
                        if file.is_file():
                            archive.write(file, file.relative_to(src))
            else:
                self.real_run(["unzip", "-oqq", src, "-d", dest], check=True)
                if self.fail == "repack":
                    info = dest / "Acceptance.app/Contents/Info.plist"
                    info.write_bytes(plistlib.dumps({"CFBundleExecutable": "Other"}))
        elif command[2] == "cp":
            self.assertEqual(command[-1], "guest:" + self.guest + "/probe.zip")
            self.archive = hashlib.sha256(command[-2].read_bytes()).hexdigest()
            self.assertTrue(self.transfer.is_dir())
            self.step("copy")
            archive = self.transfer / "probe.zip"
            shutil.copyfile(command[-2], archive)
            if self.fail == "checksum":
                with archive.open("ab") as stream:
                    stream.write(b"altered")
        else:
            self.assertIn("rm -rf -- " + self.guest, command[-1])
            self.step("cleanup")
            self.guest_step(command[-1])

    def guest_step(self, script):
        # Never pass the production scratch path to the fixture's real shell.
        self.assertIn(self.guest, script)
        fake = str(self.transfer)
        prelude = 'sysctl() { test "$2" = kern.hv_vmm_present && echo ' + self.vm_flag + '; }\n'
        return self.real_run(["/bin/bash", "-euo", "pipefail", "-c", prelude + script.replace(self.guest, fake)],
                             capture_output=True, text=True, check=True).stdout.strip()

    def execute(self, *command, **kwargs):
        if len(command) == 1:
            self.runtime = kwargs["cwd"]
            if os.environ.get("DUO_ACCEPTANCE_BUILD_ROOT"):
                self.assertEqual(self.runtime.resolve().parent, Path("/tmp").resolve())
                self.assertFalse(self.runtime.is_relative_to(self.work))
                self.assertEqual(self.runtime.stat().st_mode & 0o077, 0)
                (self.runtime / "GuidanceHome").mkdir()
            else:
                self.assertEqual(self.runtime, self.work / "mac")
            self.assertEqual(command[0], self.work / "mac" / self.binary.relative_to(self.folder))
            self.assertEqual(command[0].read_bytes(), self.binary.read_bytes())
            self.step("mac")
            self.assertGreater(kwargs["timeout"], 0)
            return self.real_output(*command, **kwargs)
        self.assertEqual(command[2:4], ("exec", "guest"))
        script = command[-1]
        if "mkdir -m 700 " + self.guest in script:
            self.assertGreater(kwargs["timeout"], 0)
            self.assertLessEqual(kwargs["timeout"], 60)
            self.guest_step(script)
            if self.fail == "lost mkdir":
                self.assertTrue(self.transfer.is_dir())
                raise KeyboardInterrupt()
            if self.fail == "timeout":
                raise subprocess.TimeoutExpired(command, kwargs["timeout"])
            return "unexpected banner"
        self.step("vm")
        # Run the actual guest program through bash, with an isolated root and
        # replacements for macOS utilities. Use the actual archive and shasum.
        prelude = ('cd() { if [[ "$1" == "$REMOTE" ]]; then builtin cd "$ROOT"; else builtin cd "$1"; fi; }\n'
                   'ditto() { unzip -qq "$3" -d "$4"; }\n'
                   'codesign() { test "$VALID" = yes && test -x "$4" && touch .verified; }\n')
        script = script.replace("/usr/bin/caffeinate -di ", "")
        shell = command[command.index("--") + 1:-1]
        self.assertGreater(kwargs["timeout"], 0)
        with patch.dict(os.environ, REMOTE=self.guest, ROOT=str(self.transfer), OBSERVED=str(self.observed),
                        FAIL=self.fail, VALID="no" if self.fail == "guest signature" else "yes"):
            return self.real_output(*shell, prelude + script, cwd=self.work, **kwargs)

    def pair(self):
        with patch("secrets.token_hex", return_value="a" * 32), \
                patch.object(subprocess, "run", side_effect=self.platform), patch.object(local, "output", self.execute):
            return local.run_pair(self.folder, "guest", self.work)

    def test_isolated_copy_retry_only_after_cleanup_and_before_launch(self):
        with patch("secrets.token_hex", return_value="a" * 32), \
                patch.object(subprocess, "run", side_effect=self.platform), patch.object(local, "output", self.execute):
            bundle = local.package(self.folder, self.work)
            self.fail = "copy"
            with self.assertRaises(local.TransferInterrupted):
                local.guest_probe(bundle, "guest", isolated=True)
            self.assertEqual(self.calls[-2:], ["copy", "cleanup"])
            self.assertFalse(self.transfer.exists())
            self.assertFalse(self.observed.exists())
            self.fail = ""
            self.assertEqual(local.observations(local.guest_probe(bundle, "guest", isolated=True)), ["guest"])
            for fail in ("checksum", "launch", "cleanup"):
                self.fail = fail
                with self.subTest(fail=fail), self.assertRaises(subprocess.CalledProcessError):
                    local.guest_probe(bundle, "guest", isolated=True)
                self.assertEqual(self.calls[-1], "cleanup")

    def test_host_checks_ownership_after_unpacking_before_launch(self):
        def lost():
            self.assertEqual(self.calls, ["signature", "team", "signature", "team"])
            raise ValueError("Lease lost")

        with patch.object(subprocess, "run", side_effect=self.platform), patch.object(local, "output") as launch:
            bundle = local.package(self.folder, self.work)
            with self.assertRaisesRegex(ValueError, "Lease lost"):
                local.host_probe(bundle, self.work, isolated=True, before_launch=lost)
            launch.assert_not_called()
            with bundle[0].open("ab") as archive:
                archive.write(b"changed")
            with self.assertRaisesRegex(ValueError, "Archive changed"):
                local.host_probe(bundle, self.work)
            launch.assert_not_called()

    def test_two_verified_copies_and_distinct_observations(self):
        self.assertEqual(self.pair(), dict(artifact=self.archive, mac=["host"], vm=["guest"]))
        self.assertTrue(self.observed.exists())
        self.assertFalse(self.transfer.exists())
        self.assertEqual(self.calls, ["signature", "team", "signature", "team", "mac", "copy", "vm", "cleanup"])

    def test_external_build_keeps_host_state_on_system_volume_and_cleans_it(self):
        with patch.dict(os.environ, DUO_ACCEPTANCE_BUILD_ROOT=str(self.work), TMPDIR=str(self.work)), \
                patch.object(tempfile, "tempdir", str(self.work)):
            self.assertEqual(self.pair()["mac"], ["host"])
            self.assertFalse(self.runtime.exists())
            self.fail = "mac"
            with self.assertRaises(subprocess.CalledProcessError):
                self.pair()
            self.assertFalse(self.runtime.exists())
            self.assertTrue(self.binary.exists())

    def test_only_matching_observations_on_both_machines_fulfil_a_plan(self):
        plan = dict(head="a" * 40, suites={"example": ["visible", "hidden"]})
        for omit in (None, "host", "guest"):
            self.binary.write_text('#!/bin/bash\nset -eu\ntest -x "$0"\necho "CASE visible"\n'
                                   'lane=host\nif [[ "$PWD" == */probe ]]; then lane=guest; test -f .verified; fi\n'
                                   f'if [[ "$lane" != "{omit}" ]]; then echo "CASE hidden"; fi\n')
            result = dict(head=plan["head"], attempt=7, results={"example": self.pair()})
            if omit:
                lane = "mac" if omit == "host" else "vm"
                with self.assertRaisesRegex(ValueError, lane + " example: hidden"):
                    gate.validate(plan, result)
            else:
                gate.validate(plan, result)
            self.assertFalse(self.transfer.exists())

    def test_timed_pair_does_not_trim_a_malformed_last_case_on_either_machine(self):
        for lane in ("mac", "vm"):
            with self.subTest(lane=lane):
                condition = "==" if lane == "vm" else "!="
                self.binary.write_text(
                    "#!/bin/bash\necho 'CASE valid'\n"
                    f"if [[ \"$PWD\" {condition} */probe ]]; then echo 'CASE hidden '; fi\n")
                with self.assertRaisesRegex(ValueError, "Malformed CASE"):
                    self.pair()
                self.assertFalse(self.transfer.exists())

    def test_invalid_final_observation_survives_capture_and_is_rejected(self):
        for last in ["CASE", "CASE ", "CASE\tname", "CASE name "]:
            log = local.output("/usr/bin/printf", "CASE valid\n%s\n", last, timeout=10)
            self.assertEqual(log, f"CASE valid\n{last}\n")
            with self.subTest(line=last), self.assertRaisesRegex(ValueError, "observation"):
                local.observations(log)

    def test_wrong_guest_identity_stops_before_transfer(self):
        self.vm_flag = "0"
        with self.assertRaises(subprocess.CalledProcessError):
            self.pair()
        self.assertNotIn("copy", self.calls)
        self.assertNotIn("vm", self.calls)
        self.assertFalse(self.transfer.exists())

    def test_interrupted_guest_creation_cleans_only_an_owned_directory(self):
        self.fail = "lost mkdir"
        with self.assertRaises(KeyboardInterrupt):
            self.pair()
        self.assertFalse(self.transfer.exists())
        self.fail = "timeout"
        with self.assertRaises(subprocess.TimeoutExpired):
            self.pair()
        self.assertFalse(self.transfer.exists())
        self.transfer.mkdir()
        saved = self.transfer / "unrelated"
        saved.write_text("existing")
        with self.assertRaises(subprocess.CalledProcessError):
            self.pair()
        self.assertEqual(saved.read_text(), "existing")
        marker = self.transfer / (".owner-" + "a" * 32)
        marker.symlink_to(saved)
        with self.assertRaises(subprocess.CalledProcessError):
            self.pair()
        self.assertEqual(saved.read_text(), "existing")
        marker.unlink()
        marker.touch()
        prior = self.transfer.rename(self.work / "prior")
        self.transfer.symlink_to(prior)
        with self.assertRaises(subprocess.CalledProcessError):
            self.pair()
        self.assertTrue(self.transfer.is_symlink())
        self.assertEqual(saved.read_text(), "existing")
        self.assertNotIn("copy", self.calls)

    def test_non_executable_or_failed_host_cannot_transfer_a_probe(self):
        self.binary.chmod(0o600)
        with self.assertRaises(PermissionError):
            self.pair()
        self.binary.write_text("#!/bin/bash\necho 'CASE host'\nexit 6\n")
        self.binary.chmod(0o700)
        with self.assertRaises(subprocess.CalledProcessError) as failure:
            self.pair()
        self.assertEqual(failure.exception.returncode, 6)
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

    def test_guest_verification_failure_prevents_launch_but_still_cleans_up(self):
        for failure in ("checksum", "guest signature"):
            self.fail = failure
            with self.subTest(failure=failure):
                with self.assertRaises(subprocess.CalledProcessError):
                    self.pair()
                self.assertFalse(self.observed.exists())
                self.assertFalse(self.transfer.exists())
                self.assertEqual(self.calls[-1], "cleanup")

    def test_extra_artifacts_or_wrong_names_stop_before_launch(self):
        extra = self.folder / "extra"
        extra.write_text("unreviewed")
        with self.assertRaisesRegex(ValueError, "one signed"):
            self.pair()
        self.binary.unlink()
        with self.assertRaisesRegex(ValueError, "Expected Acceptance"):
            self.pair()
        extra.unlink()
        self.binary.symlink_to(Path(__file__).resolve())
        with self.assertRaisesRegex(ValueError, "one signed"):
            self.pair()
        self.assertEqual(self.calls, [])

    def test_app_executable_cannot_escape_its_bundle(self):
        self.binary.unlink()
        contents = self.folder / "Acceptance.app/Contents"
        binary = contents / "MacOS/Probe"
        binary.parent.mkdir(parents=True)
        (contents / "Info.plist").write_bytes(plistlib.dumps({"CFBundleExecutable": "../Probe"}))
        with self.assertRaisesRegex(ValueError, "CFBundleExecutable"):
            local.verify_artifact(self.folder)
        (contents / "Info.plist").write_bytes(plistlib.dumps({"CFBundleExecutable": "Probe"}))
        binary.symlink_to(Path(__file__).resolve())
        with self.assertRaisesRegex(ValueError, "executable"):
            local.verify_artifact(self.folder)
        binary.unlink()
        binary.write_bytes(b"fixture")
        with patch.object(subprocess, "run", side_effect=self.platform):
            self.assertEqual(local.verify_artifact(self.folder),
                             ("Acceptance.app", "Acceptance.app/Contents/MacOS/Probe"))

    def test_app_bundle_runs_its_plist_executable_and_rejects_a_failed_launch(self):
        contents = self.folder / "Acceptance.app/Contents"
        binary = contents / "MacOS/Probe"
        binary.parent.mkdir(parents=True)
        (contents / "Info.plist").write_bytes(plistlib.dumps({"CFBundleExecutable": "Probe"}))
        self.binary.rename(binary)
        self.binary = binary
        alternative = binary.with_name("Other")
        alternative.write_text("#!/bin/bash\nexit 11\n")
        alternative.chmod(0o700)
        self.fail = "repack"
        with self.assertRaisesRegex(ValueError, "Packaged probe changed"):
            self.pair()
        self.assertNotIn("mac", self.calls)
        self.assertNotIn("copy", self.calls)
        self.fail = ""
        self.assertEqual(self.pair(), dict(artifact=self.archive, mac=["host"], vm=["guest"]))
        self.assertTrue(self.observed.is_file())
        self.assertFalse(self.transfer.exists())
        self.observed.unlink()
        self.fail = "launch"
        with self.assertRaises(subprocess.CalledProcessError) as error:
            self.pair()
        self.assertEqual(error.exception.returncode, 7)
        self.assertTrue(self.observed.is_file())
        self.assertFalse(self.transfer.exists())


if __name__ == "__main__":
    unittest.main()
