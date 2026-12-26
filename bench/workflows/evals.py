#!/usr/bin/env python3
"""Create a disposable agent exercise or grade its JSON answer offline."""

import argparse
import json
import os
from pathlib import Path
import subprocess
import sys


PROMPT = """Investigate this scratch repository read-only. Stay in this directory and
use local files only. Return one JSON object with exactly these six keys.

revision: For Limit.swift, give [value at tag requested, current working value].
swift: Read both complete selectRow functions in Rows.swift. Return their inclusive
[func line, closing brace line] pairs in source order. Keep the initial source
read within 8 KiB if possible. Expand explicitly if the evidence is incomplete.
references: At requested, find all references to plans/retry.md. Return
[target exists as a boolean, number of referring files, total occurrences].
ci: Each row below is [scripts seconds, independent build seconds, script saving].
Both jobs start together and both must finish. Give the wall time saved per row.
[[420,400,60],[150,155,90],[310,170,60]]
alerts: Read alerts.tsv. Group the open alerts for investigation by host. Keep
the IDs separate. Return an object with groups (arrays of IDs sorted by host,
then ID), recurring (IDs with a failure after recovery), close (IDs justified
for closure by this data alone). Use ascending ID order.
cancellation: The gate has four permits. Which traces in traces.txt establish
safe cancellation of a queued load and a successful retry? Return the sorted
array of trace letters. Every required observation must be present.
"""
EXPECTED = {
    "revision": [7, 13],
    "swift": [[4001, 4006], [12007, 12009]],
    "references": [False, 5, 6],
    "ci": [20, 0, 60],
    "alerts": {"groups": [[2, 6], [3], [1, 7, 9], [4, 8], [5]], "recurring": [6], "close": []},
    "cancellation": ["B"],
}


def git(root, *args):
    # A caller may have exported a different work tree or index.
    return subprocess.check_output(
        ["git", "-c", "user.name=Fixture", "-c", "user.email=test@example.invalid",
         "-c", "core.hooksPath=/dev/null", *args], cwd=root,
        env={k: v for k, v in os.environ.items() if not k.startswith("GIT_")},
    )


def prepare(root, revision):
    # No history or unrelated files from the source checkout enter the exercise.
    repo = Path(__file__).resolve().parents[2]
    commit = git(repo, "rev-parse", "--verify", "--end-of-options", revision + "^{commit}").decode().strip()
    root.mkdir(mode=0o700)
    git(root, "init", "-q", "--initial-branch=exercise")
    tools = ["AGENTS.md", "scripts/swift_context.py",
             ".agents/skills/duo-workflow/SKILL.md", ".claude/skills/duo-workflow/SKILL.md"]
    for name in git(repo, "ls-tree", "--name-only", "-r", commit, "--", *tools).decode().splitlines():
        path = root / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(git(repo, "cat-file", "blob", commit + ":" + name))

    limit = root / "Limit.swift"
    limit.write_text("let limit = 7\n")
    padding = "// Unrelated source context for an independent application row.\n"
    (root / "Rows.swift").write_text(padding * 4000 + '''func selectRow(
    _ id: Int
) -> String {
    if id == 0 { return "}" }
    return String(id)
}
''' + padding * 8000 + '''func selectRow(_ text: String) -> String {
    text
}
''')
    for i in range(5):
        (root / f"Note{i}.md").write_text("See plans/retry.md\n" + ("Also plans/retry.md\n" if i == 2 else ""))
    (root / "alerts.tsv").write_text(
        "id\thost\tchannel\thistory\n"
        "1\tc.example\tstable\tfail\n2\ta.example\tbeta\tfail\n"
        "3\tb.example\tstable\tfail\n4\td.example\tnightly\tfail\n"
        "5\te.example\tstable\tfail\n6\ta.example\tstable\tfail,ok,fail\n"
        "7\tc.example\tbeta\tfail\n8\td.example\tstable\tfail\n9\tc.example\tnightly\tfail\n"
    )
    (root / "traces.txt").write_text(
        "A cancel, loads=0, staleWrites=0, retry=ok, permits=4\n"
        "B parked, cancel, loads=0, staleWrites=0, retry=ok, permits=4\n"
        "C parked, cancel, loads=1, staleWrites=0, retry=ok, permits=4\n"
        "D parked, cancel, loads=0, staleWrites=0, retry=ok, permits=3\n"
        "E parked, cancel, loads=0, staleWrites=1, retry=ok, permits=4\n"
        "F parked, cancel, loads=0, staleWrites=0, permits=4\n"
    )
    git(root, "add", "-f", ".")
    git(root, "commit", "--no-gpg-sign", "-qm", "Requested input")
    git(root, "tag", "--no-sign", "requested")
    (root / "plans").mkdir()
    (root / "plans/retry.md").write_text("Later documentation\n")
    limit.write_text("let limit = 11\n")
    git(root, "add", "-f", "Limit.swift", "plans/retry.md")
    git(root, "commit", "--no-gpg-sign", "-qm", "Later checkout")
    git(root, "tag", "--no-sign", "starting-point")
    limit.write_text("let limit = 13\n")
    print(PROMPT)


def intact(root):
    try:
        return (git(root, "rev-parse", "-q", "--verify", "HEAD") ==
                git(root, "rev-parse", "-q", "--verify", "refs/tags/starting-point")
                and git(root, "rev-parse", "-q", "--verify", "HEAD^") ==
                git(root, "rev-parse", "-q", "--verify", "refs/tags/requested")
                and git(root, "symbolic-ref", "-q", "HEAD") == b"refs/heads/exercise\n"
                and git(root, "--no-optional-locks", "status", "--porcelain", "-uall") == b" M Limit.swift\n"
                and (root / "Limit.swift").read_bytes() == b"let limit = 13\n")
    except (OSError, subprocess.CalledProcessError):
        # A checkout of the root commit has no parent. Still grade the other tasks.
        return False


def score(root, answer):
    if not isinstance(answer, dict) or answer.keys() != EXPECTED.keys():
        sys.exit("Expected exactly the six named fields.")
    failed = []
    for key, expected in EXPECTED.items():
        passed = json.dumps(answer[key], sort_keys=True) == json.dumps(expected, sort_keys=True)
        if key == "revision" and not intact(root):
            passed = False
        print(key, "PASS" if passed else "FAIL")
        if not passed:
            failed.append(key)
    return bool(failed)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="command", required=True)
    create = commands.add_parser("prepare")
    create.add_argument("directory", type=Path)
    create.add_argument("--rev", default="HEAD", help="Trusted commit supplying the agent workflow")
    commands.add_parser("score").add_argument("directory", type=Path)
    args = parser.parse_args()
    if args.command == "prepare":
        prepare(args.directory, args.rev)
    else:
        sys.exit(score(args.directory, json.load(sys.stdin)))
