# Linux package maintenance

The normal Remote check, background checks and CLI sync do not refresh
repositories or install packages. **Package maintenance** is an optional,
separately installed root helper. Each request addresses one host, one SSH
account and one package manager, even in All Hosts.

| Grant | What the account can request |
| --- | --- |
| `refresh` | Fetch metadata for **all enabled repositories** of the selected source. The operation leaves installed packages alone. |
| `upgrade` | Upgrade one or more installed packages together. The solver can add, upgrade or remove dependencies. Services may restart. |

## Decide who to trust

Give each grant only to an account you trust to exercise it directly. Anyone
who can run commands as that account can call the helper outside the Mac app.
The confirmation digest detects changes to the plan. It cannot prove that a
person saw or approved a particular screen. Package scripts and configured
hooks may run as root. Protect the SSH account, the system Python installation,
the package manager, its configuration, repositories and signing keys.

Duo checks the verified SSH peer and account and requires a matching managed
CLI that supports checks for the source. A CLI fingerprint, a manual association
or permission to copy the CLI grants no package privileges. A compromised host
can misreport results.

## Install on the Linux host

Use a reviewed copy of `LinuxCLI/admin/` from the matching revision. Work as
the host administrator from the repository root in a protected staging
directory. Keep this code out of the SSH user's home and the CLI sync area.
Use a non-root SSH login and a host with a unique, valid `/etc/machine-id`.
The helper requires `/usr/bin/sudo`, `/usr/bin/python3`, SQLite support and the
distribution's Python binding for the chosen source.

| Source | Requirements |
| --- | --- |
| `apt` | APT 2.4 or newer and `python3-apt`. Use normal package locking and trusted package sources. |
| `dnf5` | Fedora with DNF5, `python3-libdnf5`, `rpm` and the standard RPM and libdnf5 state under `/usr/lib/sysimage`. |

Verify that root controls the destination paths and their parents. Reject
untrusted links and any write access for the SSH user. For a first install, set
`source` to `apt` or `dnf5` and run as root.

```sh
source=apt
helper=/usr/local/libexec/duo-packages
install -d -o root -g root -m 0755 "$helper"
install -d -o root -g root -m 0700 /var/lib/duo-packages
install -o root -g root -m 0644 "LinuxCLI/admin/${source}_backend.py" "$helper/"
install -o root -g root -m 0755 LinuxCLI/admin/operate "$helper/"
```

Grant only the **matching lines** in both files below. Replace `duoops` with
the exact SSH login. For example, an APT refresh-only account needs just the
first line of each block.

1. Create or edit `/etc/duo-packages.allow` as a root-owned regular ASCII
   file with mode `0600`. Keep existing authorized entries. A missing file
   or group/other write permission prevents access.

```text
duoops apt refresh
duoops apt upgrade
duoops dnf5 refresh
duoops dnf5 upgrade
```

2. Use `visudo -f /etc/sudoers.d/duo-packages` to edit the root-owned
   sudoers file (mode `0440`). Check the effective configuration with
   `visudo -c`. Each rule specifies the exact executable and both arguments.

```sudoers
duoops ALL=(root) NOPASSWD: /usr/local/libexec/duo-packages/operate apt refresh
duoops ALL=(root) NOPASSWD: /usr/local/libexec/duo-packages/operate apt upgrade
duoops ALL=(root) NOPASSWD: /usr/local/libexec/duo-packages/operate dnf5 refresh
duoops ALL=(root) NOPASSWD: /usr/local/libexec/duo-packages/operate dnf5 upgrade
```

Never grant a directory, wildcard arguments, Python, a shell, a package manager
or the synced CLI through this rule. [sudoers command matching](https://manpages.ubuntu.com/manpages/noble/man5/sudoers.5.html)
permits arbitrary arguments when a rule omits them. Duo uses
[`sudo -n -k`](https://manpages.ubuntu.com/manpages/noble/man8/sudo.8.html)
to avoid prompts and ignore cached credentials. The helper separately checks
the invoking account and the allow file, including before execution.

## Preview and verify

In Remote, check the host, open **Package maintenance** and choose the
operation. Select up to 128 updates from one source. Use **Preview** to check
the host fingerprint, account, repositories and every dependency change.
APT lists numbered sources with suite names where possible. DNF5 lists repo
IDs. Backing out before **Confirm and run** leaves the package transaction
unsubmitted.

Plans expire after five minutes on the host. The helper rechecks the plan
under the package manager lock and records the request before starting the
operation. A changed plan needs a fresh preview. The protocol accepts at most
512 change rows, 512 repositories and 128 KiB per request or plan.

- APT can withhold held, phased or conflicting updates. A dirty dpkg journal
  or incomplete package configuration may need administrator attention.
- DNF5 solves from the system cache with plugins disabled. It requires package
  signature checking for incoming RPMs. Expired or unavailable metadata,
  version locks, exclusions and transactions that cannot fit one change per
  name and architecture can prevent an upgrade. Leave complex multi-version
  changes to the host administrator.
- A successful refresh and a complete follow-up check are separate results.
  For example, a Fedora account's own cached metadata can take precedence
  over newly refreshed system metadata. Investigate any remaining repository
  or architecture warning before acting on the list.

## Recovery and revocation

After a disconnect or app restart, use **Verify result** for the original
request ID before considering a new operation. **Operation history** on another
Mac with the same host, account, source and grant can retrieve the host's
records. Requests with the same ID and confirmation return the recorded state
once it exists. A different ID can start a new operation.

| Result | Next step |
| --- | --- |
| Busy, denied, unavailable or changed | Check the lock holder, grant, repositories or changed selection. Check again and request a fresh preview. |
| Pending or no receipt | The request may be running or the helper may have been interrupted. Verify the host before retrying. A crashed helper can leave a pending record indefinitely. |
| Failed or partially completed | Inspect the actual state. Some repositories or packages may have changed, even if a package script failed. |
| Completed | Compare the installed versions and check any remaining warnings from the follow-up query. |

For APT, consult APT and dpkg logs, `dpkg --audit` and `dpkg-query -W`.
For DNF5, inspect `dnf5 history list`, the matching transaction and `rpm -q`
for the affected packages. Resolve unfinished work with the host administrator.
Duo offers no general system-package rollback. **Stop tracking** clears the
local pending reference only. It leaves the host operation and receipt intact.

Remove the corresponding allow-file entry and sudoers rule to revoke a grant.
This also blocks history access for that scope. Already authorized work may
finish. To replace or uninstall the helper, revoke access and let active work
finish first. On uninstall, remove the helper and backend modules once no
grant needs them. Preserve the root-only journal at
`/var/lib/duo-packages/requests.db`. It contains account names, repository
labels, package versions, request IDs, times and results. Losing the journal
loses duplicate-request protection. Treat these records as private, including
when reassigning an account name.

## Reproduce the tests locally

Run from the repository root using a **local** Docker engine with Linux
amd64 and arm64 support, Python 3, OpenSSH and `ssh-keygen`. The image builds
need network access. Test containers use isolated package databases and no
external network. Never run the seed functions on an installed system.
The tests replace repository configuration, install synthetic packages and
deliberately trigger failing package scripts. Keep the APT fixture’s explicitly
trusted local file source confined to its disposable container.

Build the Ubuntu SSH fixture and the Fedora build image.

```sh
docker build --platform linux/amd64 -t duo-e-ssh-fixture:local - <<'EOF'
FROM ubuntu:24.04
RUN apt-get update && DEBIAN_FRONTEND=noninteractive apt-get install -y \
    --no-install-recommends python3-apt sudo openssh-server \
    && rm -rf /var/lib/apt/lists/* && rm -f /etc/ssh/ssh_host_*_key*
EOF

docker build --platform linux/arm64 -t duo-dnf-build:45 - <<'EOF'
FROM fedora:45
RUN dnf5 -y install python3-libdnf5 createrepo_c rpm-build gnupg2 rpm-sign \
    sudo shadow-utils openssh-server && dnf5 clean all
EOF
```

Prepare the Fedora SSH fixture in an isolated container. The test generates
a temporary signing key and installs the signed test packages and local
repository. Only the public test key is needed afterwards. Reseed the
fixture before reuse if its one-day signing key has expired.

```sh
(
    set -eu
    seed=$(docker create --network none --platform linux/arm64 \
        -e DUO_DNF_FIXTURE=1 duo-dnf-build:45 /usr/bin/python3 -I /test.py seed)
    trap 'docker rm -f "$seed" >/dev/null' EXIT
    docker cp LinuxCLI/tests/dnf_admin_integration.py "$seed":/test.py
    docker start -a "$seed"
    test "$(docker inspect -f '{{.State.ExitCode}}' "$seed")" = 0
    docker commit --change 'ENV DUO_DNF_FIXTURE=0' --change 'CMD ["/bin/bash"]' \
        "$seed" duo-dnf-fixture:45
)
```

The registered `cli-observations` build needs all three local images. It runs
the backend checks against the **unseeded** images and the SSH checks against
Ubuntu and seeded Fedora. The SSH harness creates temporary accounts, fresh
keys and scoped sudo grants. It connects through the local Docker socket
without publishing an SSH port. To run just these checks, use the same images
and commands below.

```sh
python3 LinuxCLI/tests/apt_admin_integration.py --platform linux/amd64 --image duo-e-ssh-fixture:local
python3 LinuxCLI/tests/dnf_admin_integration.py --platform linux/arm64 --image duo-dnf-build:45
results=$(mktemp -d)
python3 scripts/acceptance/cli-observations/maintenance.py "$results"
```

Inspect `maintenance-apt.json` and `maintenance-dnf5.json` in the results
directory. Expect success for refresh, single and batch operations, plus a
partial result for the deliberately broken package. Each fixture also pauses
a real repository fetch, disconnects the requesting SSH client and checks
the same ID over a new connection. It requires one fetch, one terminal
receipt and unchanged installed versions. The checks also cover package
locks, changed plans, unavailable repositories, revoked grants and history
access by a second key. The ordinary SSH user must be able to read refreshed
indexes and installed versions while the request journal remains private.
These standalone commands leave the signed app and VM checks for the full
acceptance run.
