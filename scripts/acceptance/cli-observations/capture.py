"""Collect test-only wire data from the matching packaged executables.

Use a local Docker daemon and pre-fetched Python images. No user directories
are mounted. DUO_GRAFF_FIXTURES may point to a folder containing the two
unpacked public v0.302.74.110 fixtures named aarch64 and x86_64.
"""
import hashlib
import io
import json
import os
from pathlib import Path
import subprocess
import sys
import tarfile

IMAGES = {
    "aarch64": ("arm64", "8ecf205d1da0963036b80808e1d91b2a92c6eb305ecf9e663b5b4934e33d0f1f"),
    "x86_64": ("amd64", "e7eb637a371cde6969075753238611dfda78dc9eeea4b5790708ebf4f1addee7"),
}


def checked(data, spec):
    if len(data) != spec["size"] or hashlib.sha256(data).hexdigest() != spec["sha256"]:
        raise ValueError("Unexpected executable")
    return data


def sample(abi, catalog):
    version = "0.302.74.110"
    entry, = [row for row in json.loads(catalog)["entries"] if row["arch"] == abi
              and row["version"] == version and row["publisher"] == "justrach/codegraff"]
    if folder := os.environ.get("DUO_GRAFF_FIXTURES"):
        return checked((Path(folder) / abi).read_bytes(), entry)
    url = f"https://github.com/justrach/codegraff/releases/download/v{version}/graff-{abi}-linux.tar.gz"
    data = subprocess.check_output(["curl", "-fsSL", "--proto", "=https", "--proto-redir", "=https",
                                    "--max-filesize", "8388608", "--max-time", "90", url])
    with tarfile.open(fileobj=io.BytesIO(data), mode="r|gz") as archive:
        for member in archive:
            if member.isfile() and member.size == entry["size"]:
                return checked(archive.extractfile(member).read(), entry)
    raise ValueError("Missing public fixture")


def main():
    endpoint = os.getenv("DOCKER_HOST") or subprocess.check_output(
        ["docker", "context", "inspect", "--format", "{{.Endpoints.docker.Host}}"], text=True).strip()
    if not endpoint.startswith("unix:///"):
        raise ValueError("Use a local Docker socket")
    folder = Path(sys.argv[1])
    catalog = (folder / "fingerprints-r4.json").read_bytes()
    builds = json.loads((folder / "manifest.json").read_bytes())["builds"]
    for abi, (platform, digest) in IMAGES.items():
        build, = [b for b in builds if b["abi"] == abi]
        with tarfile.open(folder / f"duo-linux-{abi}.tar.gz", "r:gz") as archive:
            member, = archive.getmembers()
            if not member.isfile() or member.name != "duo" or not 0 < member.size <= 4 << 20:
                raise ValueError("Unexpected CLI archive")
            binary = checked(archive.extractfile(member).read(), build)
        public = sample(abi, catalog)
        lengths = f"{len(binary)} {len(public)}\n".encode()
        # The archive is untrusted. Its process gets only ephemeral storage,
        # a synthetic executable folder and public bytes.
        command = ["docker", "--host", endpoint, "run", "--rm", "--pull=never", "--network=none",
                   "--platform", f"linux/{platform}", "--read-only", "--user=65534:65534", "--cap-drop=ALL",
                   "--security-opt=no-new-privileges", "--pids-limit=48", "--memory=384m", "--cpus=2",
                   "--tmpfs", "/fixture:rw,exec,nosuid,nodev,size=128m,uid=65534,mode=700",
                   "-e", "HOME=/fixture", "-w", "/fixture", "-i", "python@sha256:" + digest,
                   "python", "-I", "-c", Path(__file__).with_name("exercise.py").read_text()]
        result = subprocess.check_output(command, input=lengths + binary + public + catalog, timeout=150)
        if len(result) > 512 * 1024:
            raise ValueError("Unexpected trace size")
        trace = json.loads(result)
        if trace["digest"] != build["sha256"]:
            raise ValueError("Trace was not collected from the selected executable")
        # Independent schema 2 responses are replayed at the same SSH boundary.
        samples = Path(__file__).with_name("Fixtures")
        trace["packageChecks"] = {"apt": (samples / "apt-check.ndjson").read_text(),
                                  "dnf5": (samples / "dnf5-check.ndjson").read_text()}
        (folder / f"fixture-{abi}.json").write_text(json.dumps(trace))


if __name__ == "__main__":
    main()
