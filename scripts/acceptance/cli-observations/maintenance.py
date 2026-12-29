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
            echo '{LOGIN} ALL=(root) NOPASSWD: {HELPER} {source} refresh, {HELPER} {source} upgrade' >/etc/sudoers.d/duo
            chmod 0440 /etc/sudoers.d/duo
            ssh-keygen -q -t ed25519 -N '' -f /run/host
        """)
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
        shell(f"cat >{config}", f"deb [trusted=yes] {url} ./\n")
    else:
        config = "/etc/yum.repos.d/duo-refresh.repo"
        shell(f"cat >{config}", f"[duo-refresh]\nname=Extra\nbaseurl={url}\nenabled=1\ngpgcheck=1\n")
    plan = preview([])["plan"]
    assert len(plan["repositories"]) == 2 and not plan["changes"]
    shell("test ! -e /run/metadata-requests")
    assert send("refresh", "status", id=plan["id"])["records"] == []
    request = {k: plan[k] for k in ("id", "issued", "digest", "targets")}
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
    shell(f"rm {config}")


def exercise(source, shell, ssh):
    def send(scope, action, **values):
        body = json.dumps(dict(schema=1, action=action, **values))
        return json.loads(call(*ssh, f"exec /usr/bin/sudo -n -k -- {HELPER} {source} {scope}", input=body))

    def preview(targets):
        return send("upgrade" if targets else "refresh", "preview", targets=targets, id=str(uuid.uuid4()), issued=0)

    def execute(plan):
        return send(plan["scope"], "execute", **{k: plan[k] for k in ("id", "issued", "digest", "targets")})

    def policy(*scopes):
        shell("cat >/etc/duo-packages.allow", "".join(f"{LOGIN} {source} {s}\n" for s in scopes))

    def inventory():
        return shell("dpkg-query -W" if source == "apt" else "rpm -qa --qf '%{name}\\t%{evr}\\n' | sort")

    arch, current, target = ("all", "1", "2") if source == "apt" else ("noarch", "1-1", "2-1")

    def change(name):
        return dict(name="duo-" + name, arch=arch, current=current, target=target)

    before = inventory()
    assert preview([])["error"] == "denied"
    policy("refresh")
    assert preview([change("first")])["error"] == "denied"
    refresh = preview([])["plan"]
    assert refresh["repositories"] and not refresh["changes"]
    policy("upgrade")
    assert execute(refresh)["error"] == "denied" and before == inventory()
    policy("refresh", "upgrade")
    refreshed = execute(refresh)
    assert refreshed["records"][0]["result"] == "success" and inventory() == before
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
    assert send("refresh", "status", id=batch["id"])["records"] == []
    for name in ("first", "second", "shared"):
        assert f"duo-{name}\t{target}" in inventory().splitlines()
    single = preview([change("replace")])["plan"]
    assert any(row["name"] == "duo-obsolete" and not row["target"] for row in single["changes"])
    assert execute(single)["records"][0]["result"] == "success"
    assert not any(line.startswith("duo-obsolete\t") for line in inventory().splitlines())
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
