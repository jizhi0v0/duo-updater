#!/usr/bin/env python3
"""Compare the writer with reviewed v1 and v2 fixtures also read by the Swift client."""
import argparse
import json
from pathlib import Path
import shutil
import subprocess
import tempfile

from apt_integration import seed, write

FIXTURES = Path(__file__).with_name("fixtures") / "v1"


def collect(binary, scratch, legacy):
    scratch.chmod(0o755)
    full = scratch / "full"
    full.mkdir()
    seed(full, "amd64", "i386")
    missing = Path(shutil.copytree(full, scratch / "missing"))
    for path in (missing / "lists").iterdir():
        path.unlink()
    current = Path(shutil.copytree(full, scratch / "current"))
    status = current / "dpkg/status"
    text = status.read_text()
    text = text.replace("Version: 2.0-1", "Version: 3.0-1", 1)
    text = text.replace("1:2.0~rc1-3", "1:2.1-1", 2).replace("Version: 1.0-1", "Version: 2.0-1")
    write(status, text)
    write(current / "preferences", "")

    def execute(fixture, *args):
        return subprocess.run(
            ["docker", "run", "--rm", "--platform", "linux/amd64", "--network", "none",
             "--read-only", "--user", "65534:65534", "--tmpfs", "/tmp:mode=1777",
             "-v", f"{binary}:/duo:ro", "-v", f"{fixture}:/fixture:ro",
             "-e", "APT_CONFIG=/fixture/apt.conf", "debian:bookworm-slim", "/duo", *args],
            capture_output=True, text=True,
        )

    def normalized(value):
        rows = [json.loads(line) for line in value.splitlines()]
        assert value.endswith("\n")
        for row in rows:
            if row.get("type") == "summary":
                # The only time-dependent values from the shared APT fixture.
                summary_time = row["checkedAt"]
                row["checkedAt"] = "2026-12-08T10:00:00.123456789Z"
                assert summary_time.endswith("Z")
                for repository in row["repositories"]:
                    if repository["validUntil"]:
                        repository["validUntil"] = "2026-12-15T10:00:00Z"
        return "".join(json.dumps(row, separators=(",", ":")) + "\n" for row in rows)

    output = {}
    for name, fixture, command in [
        ("list", full, "list"),
        ("updates", full, "check"),
        ("incomplete", missing, "check"),
        ("current", current, "check"),
    ]:
        result = execute(fixture, command, "--json")
        result.check_returncode()
        output[f"{name}.ndjson"] = normalized(result.stdout)
        if not legacy:
            selected = execute(fixture, command, "--json", "--schema", "1")
            selected.check_returncode()
            assert normalized(selected.stdout) == output[f"{name}.ndjson"], name
            directed = execute(fixture, command, "--source", "apt", "--json", "--schema", "2")
            directed.check_returncode()
            wire = normalized(directed.stdout)
            header, body = wire.split("\n", 1)
            assert body == output[f"{name}.ndjson"].split("\n", 1)[1]
            assert json.loads(header)["rowCount"] == len(body.splitlines()) - (command == "check")
            output[f"../v2/{name}.ndjson"] = wire
    for name in ("incomplete", "current"):
        header, summary = output[f"{name}.ndjson"].splitlines()
        assert json.loads(header)["command"] == "check"
        assert json.loads(summary)["complete"] == (name == "current")

    capabilities = execute(full, "capabilities", "--json")
    if legacy:
        assert capabilities.returncode == 2 and not capabilities.stdout
        output["legacy-usage.txt"] = capabilities.stderr
        version = execute(full, "--version")
        version.check_returncode()
        assert version.stdout == "duo 0.1.0\n"
    else:
        capabilities.check_returncode()
        handshake = json.loads(capabilities.stdout)
        assert handshake["build"] and handshake["channel"] and handshake["version"]
        for field in ("version", "build", "channel"):
            handshake[field] = "fixture"
        output["../v2/capabilities.json"] = json.dumps(handshake, separators=(",", ":"), sort_keys=True) + "\n"
        del handshake["directory"]
        del handshake["fingerprintIndexStdin"]
        del handshake["fingerprintObservations"]
        del handshake["fingerprintBindings"]
        output["capabilities.json"] = json.dumps(handshake, separators=(",", ":"), sort_keys=True) + "\n"
        unsupported = execute(full, "list", "--json", "--schema", "2")
        assert unsupported.returncode == 2 and not unsupported.stdout
    return output


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("binary", type=Path)
    parser.add_argument("--record", choices=["legacy", "current"])
    args = parser.parse_args()
    with tempfile.TemporaryDirectory(prefix="duo-protocol-") as directory:
        samples = collect(args.binary.resolve(), Path(directory).resolve(), args.record == "legacy")
    for name, sample in samples.items():
        path = FIXTURES / name
        if args.record == "legacy" or (args.record == "current" and name.startswith("../v2/")):
            write(path, sample)
        else:
            assert path.read_text() == sample, name
    print(f"Linux protocol v1/v2: {len(samples)} fixtures matched")
