"""Run the release ELF on stock Fedora without network, root or writable system state."""
import json
from pathlib import Path
import subprocess
import sys

binary = Path(sys.argv[1]).resolve()
platform = sys.argv[2]


def run(*args, success=True):
    result = subprocess.run([
        "docker", "run", "--rm", "--platform", platform, "--network", "none",
        "--read-only", "--user", "65534:65534", "--tmpfs", "/tmp:mode=1777",
        "-e", "HOME=/tmp", "-v", f"{binary}:/duo:ro", "fedora:43", *args,
    ], capture_output=True, text=True, timeout=90)
    assert (result.returncode == 0) == success, (args, result.stderr)
    if not success:
        assert not result.stdout and "DNF5 offline query failed" in result.stderr, result
    return result.stdout


caps = json.loads(run("/duo", "capabilities", "--json"))
assert [s["id"] for s in caps["directory"]["sources"]] == ["dnf5", "fingerprints"]
assert caps["backend"] == "dnf5" and caps["fingerprintIndexStdin"] is True
assert caps["operations"] == {} and not caps["queryCache"]
for flag, scope in [([], "--installed"), (["--manual-only"], "--userinstalled")]:
    expected = run("dnf5", "--no-plugins", "-q", "-C", "repoquery", scope,
                   "--queryformat", r"%{name}|%{arch}|%{evr}\n")
    wire = run("/duo", "list", "--source", "dnf5", "--json", "--schema", "2", *flag)
    header, *rows = map(json.loads, wire.splitlines())
    assert header["rowCount"] == len(rows) > 0 and header["source"] == "dnf5"
    assert sorted(r["entryID"] for r in rows) == sorted(expected.splitlines())
# The stock image has no repository metadata. Never publish a false empty check.
run("/duo", "check", "--source", "dnf5", "--json", "--schema", "2", success=False)
print("Fedora 43 DNF5 inventory, manual scope, aliases and missing cache passed")

# A read-only mount alone would mask SQLite writes by a privileged caller.
# Test an excluded, manually installed RPM on a disposable writable filesystem.
subprocess.run([
    "docker", "run", "--rm", "--platform", platform, "--network", "none",
    "-v", f"{binary}:/duo:ro", "fedora:43", "sh", "-ec", """
        cd /usr/lib/sysimage/rpm
        printf '\\nexclude=dnf5\\n' >> /etc/dnf/dnf.conf
        before=$(sha256sum rpmdb.sqlite*)
        /duo capabilities --json >/dev/null
        /duo list --source dnf5 --json --schema 2 --manual-only > /tmp/list
        grep -q '"name":"dnf5"' /tmp/list
        test "$before" = "$(sha256sum rpmdb.sqlite*)"
    """
], check=True, timeout=90)

# Unsupported state layouts must not silently turn into an empty inventory.
subprocess.run([
    "docker", "run", "--rm", "--platform", platform, "--network", "none",
    "-v", f"{binary}:/duo:ro", "fedora:43", "sh", "-ec", """
        check_rejected() {
            if /duo list --source dnf5 --json --schema 2 >/tmp/output 2>/tmp/error; then exit 1; fi
            test ! -s /tmp/output
            grep -q 'unsupported DNF or RPM state path' /tmp/error
        }
        echo '%_dbpath /different' >/root/.rpmmacros
        check_rejected
        : >/root/.rpmmacros
        printf '\\nsystem_state_dir=/different\\n' >>/etc/dnf/dnf.conf
        check_rejected
        PATH=/nonexistent /duo capabilities --json >/tmp/empty
        grep -q '"backend":"none"' /tmp/empty
        grep -q '"id":"fingerprints"' /tmp/empty
    """
], check=True, timeout=90)
