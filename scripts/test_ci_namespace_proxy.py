import os
from pathlib import Path
import subprocess
import tempfile
import unittest

from check_ci_results import passed


class Proxy(unittest.TestCase):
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
        for mode in ("remote", "fallback", ""):
            for proxy in ("success", "cancelled", "failure", "skipped"):
                jobs["proxy"] = {"result": proxy, "outputs": {"mode": mode}}
                for local in ("success", "failure", "skipped", "cancelled"):
                    jobs["unsigned-fallback"] = {"result": local}
                    self.assertEqual(passed(jobs, mini=True), proxy == "success" and
                                     (mode, local) in {("remote", "skipped"), ("fallback", "success")})
                    self.assertFalse(passed(jobs))


if __name__ == "__main__":
    unittest.main()
