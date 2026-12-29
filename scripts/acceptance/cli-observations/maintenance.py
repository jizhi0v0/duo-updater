"""Exercise the shipped admin helper on disposable, network-isolated Linux hosts.

See LinuxCLI/ADMIN.md for the two local fixture images. No user SSH settings,
system package directories or private keys are mounted into a container.
"""
from concurrent.futures import ThreadPoolExecutor
from contextlib import contextmanager
import json
from pathlib import Path
import shlex
import shutil
import subprocess
import sys
import tempfile
import uuid

ROOT = Path(__file__).resolve().parents[3]
ADMIN = "/usr/local/libexec/duo-packages"
HELPER = ADMIN + "/operate"
LOGIN = "observer"
IMAGES = {"apt": ("amd64", "duo-e-ssh-fixture:local"), "dnf5": ("arm64", "duo-dnf-fixture:45")}

# Serve a second copy of the seeded repository over the container's loopback.
# The metadata request gives us a precise point to disconnect the SSH client.
REPOSITORY = """
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
import time

class Repository(SimpleHTTPRequestHandler):
    def do_GET(self):
        if self.path.endswith(("/Packages", "/repodata/repomd.xml")):
            with open("/run/metadata-requests", "a") as log:
                print(self.path, file=log)
            while not Path("/run/release-metadata").exists():
                time.sleep(.05)
        super().do_GET()

server = ThreadingHTTPServer(("127.0.0.1", 0), Repository)
Path("/run/repository-port").write_text(str(server.server_port))
server.serve_forever()
"""


def call(*args, **kwargs):
    return subprocess.check_output(args, text=True, timeout=120, **kwargs)


def sudoers(shell, *grants):
    rules = "".join(f"{account} ALL=(root) NOPASSWD: {HELPER} {source} {scope}\n"
                    for account, source, scope in grants)
    shell("cat >/etc/sudoers.d/duo; chmod 0440 /etc/sudoers.d/duo", rules)


def policy(shell, *grants):
    rules = "".join(f"{account} {source} {scope}\n" for account, source, scope in grants)
    shell("cat >/etc/duo-packages.allow; chmod 0600 /etc/duo-packages.allow", rules)


@contextmanager
def host(source):
    platform, image = IMAGES[source]
    endpoint = call("docker", "context", "inspect", "--format", "{{.Endpoints.docker.Host}}").strip()
    if not endpoint.startswith("unix:///"):
        raise ValueError("A local Docker socket is required")
    docker = [shutil.which("docker"), "--host", endpoint]
    container = call(*docker, "run", "--rm", "-d", "--pull=never", "--platform", "linux/" + platform,
                     "--network", "none", "--hostname", "localhost", image, "sleep", "900").strip()
    try:
        def shell(script, data=""):
            return call(*docker, "exec", "-i", container, "/bin/sh", "-eu", "-c", script, input=data)

        shell(f"""
            mkdir -p /run/sshd {ADMIN}
            install -d -m 0700 /var/lib/duo-packages
            echo {uuid.uuid4().hex} > /etc/machine-id
            id {LOGIN} >/dev/null 2>&1 || useradd -m -s /bin/bash {LOGIN}
            usermod -p "*" {LOGIN}
            ssh-keygen -q -t ed25519 -N '' -f /run/host
        """)
        sudoers(shell, (LOGIN, source, "refresh"), (LOGIN, source, "upgrade"))
        for name in ("operate", source + "_backend.py"):
            call(*docker, "cp", str(ROOT / "LinuxCLI/admin" / name), f"{container}:{ADMIN}/{name}")
        shell(f"chown -R root:root {ADMIN}; chmod 0755 {HELPER}")
        if source == "apt":
            call(*docker, "cp", str(ROOT / "LinuxCLI/tests/apt_admin_integration.py"), container + ":/seed.py")
            shell("""cd /; DUO_APT_FIXTURE=1 python3 -c 'import seed; seed.seed()'; apt-mark manual duo-first""")
        with tempfile.TemporaryDirectory() as tmp:
            key = Path(tmp) / "key"
            call("ssh-keygen", "-q", "-t", "ed25519", "-N", "", "-C", "fixture", "-f", key)
            shell("cat >/etc/fixture.pub", key.with_suffix(".pub").read_text())
            known = Path(tmp) / "hosts"
            known.write_text("fixture.invalid " + shell("cat /run/host.pub"))
            proxy = shlex.join(docker + ["exec", "-i", container, "/usr/sbin/sshd", "-i",
                               "-f", "/dev/null", "-h", "/run/host", "-o", "PasswordAuthentication=no",
                               "-o", "KbdInteractiveAuthentication=no", "-o", "AuthorizedKeysFile=/etc/fixture.pub"])
            ssh = ["ssh", "-F", "/dev/null", "-o", "BatchMode=yes", "-o", "IdentityAgent=none",
                   "-o", "IdentitiesOnly=yes", "-i", str(key), "-o", "ProxyCommand=" + proxy,
                   "-o", "UserKnownHostsFile=" + str(known), "-o", "StrictHostKeyChecking=yes",
                   LOGIN + "@fixture.invalid"]
            yield shell, ssh
    finally:
        subprocess.run([*docker, "rm", "-f", container], check=True, stdout=subprocess.DEVNULL)


def confirmation(plan):
    return {k: plan[k] for k in ("id", "issued", "digest", "targets")}


def disconnect_refresh(source, shell, ssh, preview, send):
    repo = "/var/tmp/duo-apt-repo" if source == "apt" else "/var/tmp/duo-dnf-repo"
    shell("cat >/run/repository.py", REPOSITORY)
    port = shell(f"""
        cd {repo}
        python3 -I /run/repository.py </dev/null >/dev/null 2>&1 &
        timeout 30 sh -c 'until test -s /run/repository-port; do sleep .05; done'
        cat /run/repository-port
    """)
    url = f"http://127.0.0.1:{int(port)}/"
    if source == "apt":
        config = "/etc/apt/sources.list.d/duo-refresh.list"
        indexes = "/var/lib/apt/lists/127.0.0.1*Packages*"
        shell(f"cat >{config}", f"deb [trusted=yes] {url} ./\n")
    else:
        config = "/etc/yum.repos.d/duo-refresh.repo"
        indexes = "/var/cache/libdnf5/duo-refresh-*/repodata/*"
        shell(f"cat >{config}", f"[duo-refresh]\nname=Extra\nbaseurl={url}\nenabled=1\ngpgcheck=1\n")
    plan = preview([])["plan"]
    assert len(plan["repositories"]) == 2 and not plan["changes"]
    shell("test ! -e /run/metadata-requests")
    assert send("refresh", "status", id=plan["id"])["records"] == []
    request = confirmation(plan)
    command = f"exec /usr/bin/sudo -n -k -- {HELPER} {source} refresh"
    with subprocess.Popen([*ssh, command], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True) as client:
        try:
            client.stdin.write(json.dumps(dict(schema=1, action="execute", **request)))
            client.stdin.close()
            shell("timeout 30 sh -c 'until test -s /run/metadata-requests; do sleep .05; done'")
            pending, = send("refresh", "status", id=plan["id"])["records"]
            assert pending["plan"] == plan and pending["result"] == "pending" and "finished" not in pending
        finally:
            client.kill()
        assert client.wait(timeout=10) < 0 and not client.stdout.read()

    # Recover through status alone. The helper holds its lock until it has
    # committed the terminal receipt, even after the original SSH client exits.
    assert send("refresh", "status", id=plan["id"])["records"] == [pending]
    shell("touch /run/release-metadata; python3 -I -", """
import fcntl
with open("/var/lib/duo-packages/lock") as lock:
    fcntl.flock(lock, fcntl.LOCK_SH)
""")
    terminal, = send("refresh", "status", id=plan["id"])["records"]
    assert terminal["plan"] == plan and terminal["started"] == pending["started"]
    assert terminal["result"] == "success" and terminal["finished"] >= terminal["started"], terminal
    history = send("refresh", "history")["records"]
    assert len(history) == 2 and [r["plan"] for r in history].count(plan) == 1
    assert len(shell("cat /run/metadata-requests").splitlines()) == 1
    # The original repository has the same packages. Open the new indexes
    # directly so a readable old copy cannot hide a private download.
    call(*ssh, f"cat {indexes} >/dev/null")
    shell(f"rm {config}")


def client(source, ssh):
    def send(scope, action, *, expect_sudo_refusal=False, **values):
        body = json.dumps(dict(schema=1, action=action, **values))
        command = f"exec /usr/bin/sudo -n -k -- {HELPER} {source} {scope}"
        response = subprocess.run([*ssh, command], input=body, capture_output=True, text=True, timeout=120)
        if expect_sudo_refusal:
            assert response.returncode == 1 and not response.stdout and "sudo:" in response.stderr
            return
        assert response.returncode == 0, (source, scope, action, response.returncode)
        return json.loads(response.stdout)
    return send


def recover_with_new_key(source, shell, ssh):
    # Only the second key is accepted. This client starts without a plan or ID.
    with tempfile.TemporaryDirectory() as tmp:
        key = Path(tmp) / "peer"
        call("ssh-keygen", "-q", "-t", "ed25519", "-N", "", "-C", "peer", "-f", key)
        peer = ssh.copy()
        index = peer.index("-i") + 1
        original = Path(peer[index]).with_suffix(".pub").read_text()
        peer[index] = str(key)
        shell("cat >/etc/fixture.pub", key.with_suffix(".pub").read_text())
        try:
            send = client(source, peer)
            entry, = send("upgrade", "history")["records"]
            entry.pop("sequence")
            status = send("upgrade", "status", id=entry["plan"]["id"])
            assert status["records"] == [entry]
            return status
        finally:
            shell("cat >/etc/fixture.pub", original)


def check_access(source, shell, ssh, record):
    send = client(source, ssh)
    plan = record["records"][0]["plan"]
    refresh = (LOGIN, source, "refresh")
    upgrade = (LOGIN, source, "upgrade")
    other_account = ("observer2", source, "upgrade")
    other_source = (LOGIN, "dnf5" if source == "apt" else "apt", "upgrade")
    shell("useradd -m -p '*' -s /bin/bash observer2")
    peer = client(source, [*ssh[:-1], "observer2@fixture.invalid"])
    reads = (("history", {}), ("status", {"id": plan["id"]}))
    replay = confirmation(plan)

    # Revoke each layer independently, including access to an existing receipt.
    sudoers(shell, refresh, upgrade, other_account)
    policy(shell, other_account)
    for action, values in (*reads, ("execute", replay)):
        assert send("upgrade", action, **values) == {"schema": 1, "error": "denied"}
    for action, values in reads:
        assert peer("upgrade", action, **values)["records"] == []
    policy(shell, refresh, upgrade)
    sudoers(shell, refresh)
    for action, values in (*reads, ("execute", replay)):
        send("upgrade", action, expect_sudo_refusal=True, **values)
    assert send("refresh", "history")["records"]

    # Both grants match. The helper must still filter by source and scope.
    sudoers(shell, refresh, upgrade, other_source)
    policy(shell, refresh, upgrade, other_source)
    alternate = client(other_source[1], ssh)
    for action, values in reads:
        assert alternate("upgrade", action, **values)["records"] == []
    assert send("refresh", "status", id=plan["id"])["records"] == []
    history = send("refresh", "history")["records"]
    assert len(history) == 2 and all(r["plan"]["scope"] == "refresh" for r in history)
    sudoers(shell, refresh, upgrade)
    policy(shell, refresh, upgrade)
    assert recover_with_new_key(source, shell, ssh) == record
    print(source, "SSH grants, revocations, account/source/scope isolation and second-key recovery verified")


def check_pagination(send, preview, execute):
    expected = [row["plan"]["id"] for row in send("refresh", "history")["records"]]
    for _ in range(9):
        plan = preview([])["plan"]
        receipt, = execute(plan)["records"]
        assert receipt["plan"] == plan and receipt["result"] == "success"
        expected.insert(0, plan["id"])
    first = send("refresh", "history")["records"]
    assert len(first) == 10
    second = send("refresh", "history", before=first[-1]["sequence"])["records"]
    assert len(second) == 1
    rows = first + second
    assert [row["plan"]["id"] for row in rows] == expected
    assert all(a["sequence"] > b["sequence"] for a, b in zip(rows, rows[1:]))
    assert send("refresh", "history", before=second[-1]["sequence"])["records"] == []


def exercise(source, shell, ssh):
    send = client(source, ssh)

    if source == "apt":
        shell("cat >/etc/apt/apt.conf.d/99duo-test", """
APT::Update::Post-Invoke { "echo refresh > /run/duo-refresh-marker"; };
DPkg::Pre-Invoke { "echo upgrade > /run/duo-upgrade-marker"; };
""")
        packages = "dpkg-query -W"
        metadata = """
test -r /var/lib/apt/extended_states
apt-cache -o Dir::Cache::pkgcache= -o Dir::Cache::srcpkgcache= show duo-held=2 | grep -qx 'Version: 2'
"""
    else:
        packages = r"rpm -qa --qf '%{name}\t%{evr}\n'"
        metadata = """
for file in /usr/lib/sysimage/libdnf5/*.toml; do test -r "$file"; done
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
dnf5 --no-plugins -C -q --setopt="cachedir=$tmp" --setopt="logdir=$tmp" --setopt='*.skip_if_unavailable=False' \
    --setopt=build_cache=False repoquery --available --queryformat '%{name}=%{evr}' duo-dependent | grep -qx 'duo-dependent=2-1'
"""

    def preview(targets):
        return send("upgrade" if targets else "refresh", "preview", targets=targets, id=str(uuid.uuid4()), issued=0)

    def execute(plan):
        return send(plan["scope"], "execute", **confirmation(plan))

    def inventory(after=None):
        # Open system indexes afresh as the SSH user. The selected repository
        # versions are never installed, so the package database cannot mask a
        # metadata permission failure.
        checks = f'test "$(id -un)" = {LOGIN}\n'
        if after:
            journal = "/var/lib/duo-packages/requests.db"
            assert shell(f"stat -c '%u:%a' {journal}").strip() == "0:600"
            checks += f"test ! -r {journal}\n"
            if source == "apt":
                checks += f'test "$(cat /run/duo-{after}-marker)" = {after}\n'
        observed = call(*ssh, "sh -eu", input=checks + metadata + packages)
        rows = sorted(observed.splitlines())
        assert rows and rows == sorted(shell(packages).splitlines())
        return rows

    arch, current, target = ("all", "1", "2") if source == "apt" else ("noarch", "1-1", "2-1")

    def change(name):
        return dict(name="duo-" + name, arch=arch, current=current, target=target)

    before = inventory()
    assert preview([])["error"] == "denied"
    refresh_grant, upgrade_grant = (LOGIN, source, "refresh"), (LOGIN, source, "upgrade")
    policy(shell, refresh_grant)
    assert preview([change("first")])["error"] == "denied"
    refresh = preview([])["plan"]
    assert refresh["repositories"] and not refresh["changes"]
    policy(shell, upgrade_grant)
    assert execute(refresh)["error"] == "denied" and before == inventory()
    policy(shell, refresh_grant, upgrade_grant)
    sudoers(shell, upgrade_grant)
    send("refresh", "execute", expect_sudo_refusal=True, **confirmation(refresh))
    sudoers(shell, refresh_grant, upgrade_grant)
    assert send("refresh", "status", id=refresh["id"])["records"] == []
    refreshed = execute(refresh)
    assert refreshed["records"][0]["result"] == "success" and inventory("refresh") == before
    assert execute(refresh) == refreshed
    disconnect_refresh(source, shell, ssh, preview, send)
    assert inventory() == before
    print(source, "SSH refresh disconnected while pending, verified success by ID, one metadata fetch, packages unchanged")

    targets = [change("first"), change("second")]
    batch = preview(targets)["plan"]
    assert len(batch["changes"]) == 3 and sum(r["name"] == "duo-shared" for r in batch["changes"]) == 1
    assert inventory() == before
    assert execute(dict(batch, digest="0" * 64))["error"] == "changed" and inventory() == before
    assert send("upgrade", "status", id=batch["id"])["records"] == []
    # Two independent SSH connections present one confirmation concurrently.
    with ThreadPoolExecutor(2) as pool:
        answers = list(pool.map(execute, (batch, batch)))
    assert any(a.get("records", [{}])[0].get("result") == "success" for a in answers), answers
    record = send("upgrade", "status", id=batch["id"])
    assert record["records"][0]["plan"] == batch and record["records"][0]["result"] == "success"
    assert execute(batch) == record
    history = send("upgrade", "history")["records"]
    assert len(history) == 1 and history[0]["plan"] == batch
    check_access(source, shell, ssh, record)
    after_batch = inventory("upgrade")
    print(source, "ordinary SSH account can read installed packages and indexes, journal remains private")
    check_pagination(send, preview, execute)
    assert inventory() == after_batch
    print(source, "SSH refresh history verified across pages of 10, 1 and 0, packages unchanged")
    for name in ("first", "second", "shared"):
        assert f"duo-{name}\t{target}" in after_batch
    single = preview([change("replace")])["plan"]
    assert any(row["name"] == "duo-obsolete" and not row["target"] for row in single["changes"])
    assert execute(single)["records"][0]["result"] == "success"
    assert not any(line.startswith("duo-obsolete\t") for line in inventory())
    broken = preview([change("broken")])["plan"]
    partial = execute(broken)
    assert partial["records"][0]["result"] == "partial" and execute(broken) == partial
    return dict(refresh=refreshed, batch=record, partial=partial, single=send("upgrade", "status", id=single["id"]))


if __name__ == "__main__":
    for source in IMAGES:
        with host(source) as (shell, ssh):
            trace = exercise(source, shell, ssh)
            (Path(sys.argv[1]) / f"maintenance-{source}.json").write_text(json.dumps(trace))
            print(source, "SSH execution and remote receipts verified")
