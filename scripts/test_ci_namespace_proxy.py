import os
from pathlib import Path
import subprocess
import tempfile
import unittest

from unittest.mock import Mock, patch
import ci_proxy_queue as queue
from check_ci_results import passed


class Proxy(unittest.TestCase):
    @patch.dict(os.environ, GITHUB_RUN_ATTEMPT="1")
    def test_wait_only_for_the_app_queue(self):
        queued = dict(id=1, status="queued", created_at="1970-01-01T00:00:00Z")
        running = dict(queued, status="in_progress")
        for state in (running, None, dict(queued, status="completed")):
            self.assertEqual(queue.decide(lambda: state), "local")
        for latest, expected in [(running, "local"), (None, "local"),
                                 (dict(queued, id=2), "local"), (queued, "proxy")]:
            wait = Mock()
            self.assertEqual(queue.decide(Mock(side_effect=[queued, latest]),
                                          Mock(side_effect=[5, 60]), wait), expected)
            wait.assert_called_once_with(55)
        self.assertEqual(queue.decide(lambda: queued, lambda: 60), "proxy")
        self.assertEqual(queue.decide(Mock(side_effect=[queued, running]), lambda: 60.1), "local")
        self.assertEqual(queue.decide(Mock(side_effect=OSError)), "local")
        with patch.dict(os.environ, GITHUB_RUN_ATTEMPT="2"):
            self.assertEqual(queue.decide(lambda: None), "fallback")

    def test_handoff_is_per_attempt_and_consumed_once(self):
        with tempfile.TemporaryDirectory() as d:
            output = Path(d) / "output"
            with patch.dict(os.environ, HOME=d, GITHUB_RUN_ID="42", GITHUB_RUN_ATTEMPT="1",
                            GITHUB_OUTPUT=str(output)), patch.object(queue, "decide", return_value="proxy"):
                queue.main("proxy")
                with patch.dict(os.environ, GITHUB_RUN_ATTEMPT="2"):
                    queue.main("app")
                queue.main("app")
                queue.main("app")
            self.assertEqual(output.read_text().splitlines(),
                             ["route=proxy", "route=local", "route=proxy", "route=local"])

    def test_provisioning_and_build_outcomes(self):
        for case, expected in (("quota", "fallback"), ("ok", "remote"),
                               ("compile", ""), ("lost", "")):
            with self.subTest(case=case), tempfile.TemporaryDirectory() as d:
                root = Path(d)
                for tool, command in {
                    "curl": "touch cli.tgz",
                    "shasum": "cat >/dev/null",
                    "tar": "cp \"$RUNNER_TEMP/fake\" nsc",
                    "git": "echo archive",
                    "fake": """
                    case "$1" in
                        auth) exit 0 ;;
                        create) [ "$CASE" != quota ] || exit 1; echo mac > instance ;;
                        ssh)
                            if [[ "$4" == mkdir* ]]; then cat >/dev/null; exit 0; fi
                            if [[ "$CASE" == lost ]]; then exit 0; fi
                            echo 'App and CLI unsigned Release builds passed.'
                            if [[ "$CASE" == compile ]]; then exit 23; fi ;;
                        destroy) echo "$2" > "$RUNNER_TEMP/destroyed" ;;
                        *) exit 2 ;;
                    esac
                    """,
                }.items():
                    (root / tool).write_text("#!/bin/bash\n" + command + "\n")
                    (root / tool).chmod(0o700)
                output = root / "output"
                output.touch()
                result = subprocess.run(["bash", Path(__file__).with_name("ci_namespace_proxy.sh")],
                                        env=dict(os.environ, PATH=d + ":" + os.environ["PATH"],
                                                 RUNNER_TEMP=d, GITHUB_OUTPUT=str(output),
                                                 GITHUB_SHA="head", CASE=case), capture_output=True)
                self.assertEqual(result.returncode == 0, bool(expected), result.stderr)
                self.assertEqual(output.read_text().strip(), "mode=" + expected if expected else "")
                self.assertFalse(list(root.glob("proxy.*")))
                if case != "quota":
                    self.assertEqual((root / "destroyed").read_text(), "mac\n")

    def test_required_gate(self):
        jobs = {name: {"result": "success"} for name in ("route", "swift", "app", "release", "ifchange")}
        jobs["nightly-data"] = {"result": "skipped"}
        jobs["mini-plan"] = {"result": "success", "outputs": {"proxy": "true"}}
        self.assertFalse(passed(jobs, mini=True))
        jobs["proxy"] = {"result": "success", "outputs": {"mode": "local"}}
        jobs["unsigned-fallback"] = {"result": "skipped"}
        for outcome in ("success", "skipped", "failure", ""):
            jobs["app"]["outputs"] = {"unsigned": outcome}
            self.assertEqual(passed(jobs, mini=True), outcome == "success")
        for mode in ("remote", "fallback", "proxy", ""):
            for proxy in ("success", "cancelled", "failure", "skipped"):
                jobs["proxy"] = {"result": proxy, "outputs": {"mode": mode}}
                for local in ("success", "failure", "skipped", "cancelled"):
                    jobs["unsigned-fallback"] = {"result": local}
                    self.assertEqual(passed(jobs, mini=True), proxy == "success" and
                                     (mode, local) in {("remote", "skipped"), ("fallback", "success")})
                    self.assertFalse(passed(jobs))


if __name__ == "__main__":
    unittest.main()
