# Duo for Linux

`duo` reads local APT data on Debian and Ubuntu and DNF5 data on Fedora.
Run it as a normal user. It does not refresh repositories or install packages.

For optional Remote operations in the Mac app, see the [separate administrator helper](ADMIN.md). Syncing this CLI never installs that helper.

## APT

Commands without a source selector use dpkg and APT.
They read the local package database and APT indexes, including the configured
sources, architectures and pins. Both commands use APT's configured dpkg
database directory, where dpkg expects the database file to be named `status`.

```sh
duo list
duo check
duo check --json
```

- `list` lists installed deb packages, including dependencies and held packages.
- `check` lists installed packages with a newer APT candidate version. Held
  packages can appear here. Pins and the Debian version ordering govern the
  result. APT's upgrade solver can defer a candidate, for example during a
  phased rollout.
- Both commands work offline. APT may use the system temporary directory while
  reading Release files. The package database, indexes and binary caches are
  read-only for these commands.

## Fedora and DNF5

Linux CLI 0.5.0 adds the following queries for Fedora with DNF5.

```sh
duo list --source dnf5 --json --schema 2
duo check --source dnf5 --json --schema 2 --manual-only
```

The inventory uses DNF5's installed packages or its user-installed subset.
It includes excluded packages. Updates follow DNF5's offline
`repoquery --upgrades --latest-limit=1` with configured exclusions applied and plugins
disabled. Each installed name, architecture and epoch-version-release tuple
has its own entry. Only the newest installed instance of an architecture is
paired with its upgrade. An unmatched architecture makes the check incomplete.

The reader uses Fedora's standard SQLite RPM database and libdnf5 state
under `/usr/lib/sysimage`. It rejects custom state paths and checks for configuration changes before returning. It copies inputs into a temporary installroot,
including repository metadata for checks. Allow temporary space for those
copies. Account metadata takes precedence over the system copy of the same
repository. Missing required metadata fails the check. Expired metadata
can still yield candidates with `complete: false`. Incomplete checks include
`dnf5.staleRepositories` (repository IDs) and `dnf5.unmatchedPackages`
(package names with no matching installed architecture). Refresh the affected
repository metadata on the host before repeating an offline check. DNF5 results are not
cached by Duo. Fedora's `yum` alias shares the DNF5 source. Classic Yum
and DNF4 are outside this coverage.

## JSON output

The first line identifies the platform, command and schema. Each subsequent line
is a JSON object. Package identity is the pair `(name, architecture)`.

```jsonl
{"schemaVersion":1,"platform":"linux","command":"list"}
{"name":"example","architecture":"all","installedVersion":"1:2.0~rc1-3","held":true}
```

`check` adds the candidate version and APT's source descriptions, then emits a
summary even when there are zero candidates. Candidate sources describe where
that version is currently available. An empty array means APT reported no
repository source for the selected version.

```jsonl
{"schemaVersion":1,"platform":"linux","command":"check"}
{"name":"example","architecture":"all","installedVersion":"1:2.0~rc1-3","held":true,"candidateVersion":"1:2.0-3","candidateSources":["https://repo.example.invalid stable/main amd64 Packages"]}
{"type":"summary","checkedAt":"2026-12-08T08:00:00Z","indexCoverage":"partial","complete":false,"unresolvedPackages":[],"repositories":[{"source":"https://repo.example.invalid/dists/stable/","releaseFile":"/var/lib/apt/lists/repo.example.invalid_dists_stable_InRelease","date":"2026-12-07T00:00:00Z","validUntil":"2026-12-14T00:00:00Z","expired":false,"indexes":[{"description":"https://repo.example.invalid stable/main amd64 Packages","architecture":"amd64","file":"/var/lib/apt/lists/repo.example.invalid_dists_stable_main_binary-amd64_Packages.lz4"}]},{"source":"https://missing.example.invalid/dists/stable/","releaseFile":null,"date":null,"validUntil":null,"expired":false,"indexes":[{"description":"https://missing.example.invalid stable/main amd64 Packages","architecture":"amd64","file":null}]}]}
```

`indexCoverage` is `none` when no configured package index is present,
`partial` when some expected files are missing, and `complete` when all
expected files are present. The summary's `complete` also requires that APT
resolved every installed package and that no Release has passed its published
`validUntil`. A repository may omit `Date` or `Valid-Until`. A null expiry
means the metadata provides no expiry. `checkedAt` is the query start time.
Package manager diagnostics go to stderr. A command or parse failure exits
nonzero. If the indexes, sources, pins or dpkg status change during a query,
`check` exits nonzero so its candidates and metadata describe the same state. A report
with incomplete coverage still exits successfully and
includes the candidates supported by the available indexes.

## Standalone downloads

Download the archive for your machine from a successful Linux CLI workflow run.
Each archive contains an executable named `duo`. Extract it and run
`./duo --version` to check the binary before running `./duo list` or `./duo check`.

| Machine architecture | Archive | Container coverage |
| --- | --- | --- |
| `x86_64` | `duo-linux-x86_64.tar.gz` | Debian 12/13, Ubuntu 22.04/24.04/26.04, Fedora 43 |
| `aarch64` | `duo-linux-aarch64.tar.gz` | Debian 12/13, Ubuntu 22.04/24.04/26.04, Fedora 43 |
| `i686` | `duo-linux-i686.tar.gz` | Debian 12/13 i386 userland |
| `armv7l` (armhf) | `duo-linux-armv7.tar.gz` | Debian 12/13, Ubuntu 22.04/24.04/26.04 |
| `ppc64le` | `duo-linux-powerpc64le.tar.gz` | Debian 12/13, Ubuntu 22.04/24.04/26.04 |
| `riscv64` | `duo-linux-riscv64.tar.gz` | Debian 13, Ubuntu 22.04/24.04/26.04 |

The workflow builds stripped static musl executables. The integration tests run
on matching x86_64 and ARM64 runners for those two architectures, on the x86_64
runner in 32-bit mode for i686, and under QEMU for ARMv7, PowerPC and RISC-V.
Each tested archive is available under **Artifacts** on the corresponding run.

## Build and verify

On Linux with Rust and Docker installed, run from `LinuxCLI/`. This example builds
on an x86_64 machine:

```sh
rustup target add x86_64-unknown-linux-musl
cargo test --locked
cargo rustc --release --locked --target x86_64-unknown-linux-musl -- \
  -C linker=rust-lld -C target-feature=+crt-static -C link-self-contained=yes
python3 tests/apt_integration.py target/x86_64-unknown-linux-musl/release/duo \
  debian:bookworm-slim --platform linux/amd64
python3 tests/dnf_integration.py target/x86_64-unknown-linux-musl/release/duo linux/amd64
```

## Capability negotiation

Duo 0.2.0 and later support `duo capabilities --json`. On success it emits one UTF-8
JSON object with `handshakeVersion: 1`, `platform: "linux"`, `backend` (the default source),
`version`, `build`, `channel`, and an `operations` object mapping operation
names to schema numbers. The build pipeline supplies `DUO_LINUX_BUILD` and
`DUO_LINUX_CHANNEL` at compilation. Local builds default to `development`.
Product version and build identify a binary. Schema negotiation is per
operation based on the numbers supported by both ends.

Both APT operations accept `--json --schema 1`. The existing `--json` commands
continue to emit Linux schema 1. A header must name the requested operation.
Each line ends in LF, and a check ends with one summary. The consumer must also
wait for a successful exit before using the result. Missing or expired indexes
can return a valid but incomplete check. Unknown optional object keys are
allowed. New row types, incompatible field changes and incompatible coverage
semantics require a new operation schema. Unknown operations disable only
that operation.

Starting in 0.4.0, the v1 handshake also includes a version 1 `directory`.
Its `sources` array gives each detected source an `id`, display `group` and
per-operation schema arrays. For example, use
`duo check --source apt --json --schema 2`. The first line adds `source`
and `rowCount` (excluding the header and check summary). APT keeps its
existing package and summary fields. Other sources supply an opaque
`entryID`, `name`, `installedVersion` and, for checks, `candidateVersion`.
Check summaries require `checkedAt` and `complete`. DNF5 rows also include `architecture`.

Without APT or DNF5 the CLI reports `backend: "none"` and no legacy
operations. The directory can still offer a manual CLI inventory. The client can still verify and remove
the executable. A missing directory selects the legacy APT protocol. An invalid directory
fails discovery. Unsupported schemas and invalid responses fail the individual
query. A source advertising only a list is skipped by background checks.

The Mac reader recognizes 0.1.0 by the legacy usage error from the handshake
command, followed by the exact version response. It validates each requested
legacy operation against the same Linux schema 1. The shared fixture files
were captured from the x86_64 CI artifact from run 48030599976 using synthetic
APT data and normalized timestamps. `tests/protocol_fixtures.py` compares the
current writer, including explicit schema selection, against those fixtures.

## Read-only release matches

Starting with 0.6.0 the Linux x86_64 and AArch64 builds on the `ci` and
`development` channels advertise `fingerprintIndexStdin: true` and a CLI
directory source named `fingerprints`. It supports explicit lists only.
Existing APT and DNF5 selection and operations stay unchanged.

The Mac verifies the bundled index against its pinned SHA-256. If a signed
catalog has already been installed on that Mac, it can instead project its
Linux records into the same wire format. The Mac applies known revocations
in either case and supplies the `current` slot, lowercase digest and exact
bytes of the resulting index. The probe uses
that digest to check transport integrity. For a direct probe test, use a
disposable home and a reviewed input with an independently known digest.

```sh
HOME=/path/to/test-home ./duo list --source fingerprints --json --schema 3 \
  --index-stdin current "$DIGEST" < fingerprints-r4.json
python3 tests/fingerprint_integration.py ./duo
```

No index ships inside the probe. The index reader consumes at most 8 MiB
plus one byte from stdin and requires EOF. Use compact key-sorted JSON with unescaped
printable ASCII and one trailing LF. It rejects a malformed index, digest mismatch
or duplicate executable hash. The client must check the returned slot and
revision. A failed request emits no inventory for the client to accept.
The command has no check, cache or update operation.

In schema 3 only regular files with an execute bit directly under `$HOME/.local/bin`
are considered. The reader skips symlinks, nested files and extra hard links.
Paths to the directory must be free of symlinks. The scan needs procfs, allows
up to 4,096 directory entries and budgets 2 GiB for hashing candidates.
An executable that cannot be opened for lack of permission counts as
unmatched. Other I/O errors abort the list. The probe never runs a sample.

The schema 3 [fixture](tests/fixtures/v3/fingerprints.ndjson) shows the wire
format. The header carries the selected revision, `indexState`, matched
`rowCount` and an `unmatched` count. The probe checks the
ELF architecture and size before computing the complete executable SHA-256.
It repeats the identification and rechecks the directory and candidate
metadata before writing any rows. This is a best-effort point-in-time list.
Each matched copy has an opaque `entryID`. Paths, filenames and unknown
digests stay on the host. The release repository or download host in
`publisher` names the reference bytes. Installation remains `unknown`.
An exact byte match does not establish ownership or authorize execution.

### File observations in 0.7.0

For compatibility the source directory still advertises `list: [3]`. A probe
with `fingerprintObservations: [4]` also accepts an explicit schema 4 list
with `--index-stdin current`. The first LF-terminated JSON line on SSH stdin
contains a random `scanID`, a separate random `scopeSalt`, arrays of prior
`objects` and `entries`, and optionally `priorRoot`. Each value is 32 bytes
encoded as lowercase hex. In 0.7.0 the request line, including its LF, is
limited to 640 KiB, with at most 4,096 unique tokens in each array. The same
public index immediately follows. Only the public index bytes enter the
catalog digest. The client identifies the host from the authenticated SSH
session.

The NDJSON header binds the scan to the public catalog digest and revision.
It reports coverage of the direct children of `$HOME/.local/bin`, with a
salted root token, state and reasons. Missing or inaccessible roots and
unstable listings cannot prove absence. If the root identity changes, the
new listing can supply positive matches only. A partial scan can retain
independently verified matches. An initial request without `priorRoot`
can find a target. If any target is absent, that request returns partial
coverage without missing rows. Confirming absence requires a matching
`priorRoot` and a complete response explicitly accounting for the requested
objects and entries. Schema 3 never supplies such evidence.

Starting with 0.8.1, when neither objects nor entries are requested and
`$HOME` is accessible but `.local` or `bin` does not exist, the probe returns
complete coverage with zero rows, zero unmatched files and no root token.
The Mac leaves the folder unpinned for the next scan. A targeted request,
an inaccessible path or a symlink in the directory path still fails when
the folder cannot be opened. No directory is created during the scan.

Rows describe entries, so several rows can name one object. The first
direct name is marked regular, other direct names are hard links. This
ordering says nothing about creation time. A launcher follows at most
eight symlinks, resolving each hop within the pinned direct listing.
Escapes, loops and unusable targets limit coverage. The probe rechecks
each candidate under one shared 2 GiB budget, prefiltering by size and ELF
architecture except for targeted checks. It never executes files.

An exact match carries a public artifact ID. The Mac resolves the release
against its own verified catalog. Unrecognized executables contribute only
to an aggregate count unless explicitly targeted. File paths, names,
device and inode numbers and executable digests stay off the schema 4
wire. The probe saves no state. Standalone queries use a fresh salt.
See [the integration cases](tests/observations.py) for exact token
encodings and examples of links, replacements and changes in coverage.

### Explicit file associations in 0.8.0

On supported architectures a schema 4 probe can additionally advertise
`fingerprintBindings: [1]`. The first request line in 0.8.0 accepts up
to 2 MiB, including the LF. The public index limit is unchanged.

To select a file the Mac sends one entry token, no object targets and a
`bindings` object with `selection: {token, salt}` and an empty `objects`
array. The user types a single direct child’s name on the Mac. Neither
the name nor the chosen product is sent. Subsequent requests omit
`selection` and challenge only previously tracked objects, each with its
own salt. A client can still omit `bindings` for ordinary observations.

Only a selected or challenged unknown executable can return a
`contentToken`. It is a salted comparison value for this association.
It stays within the SSH session and the Mac’s local history. Never log it
or expose it through raw list output. A new file at the same name does
not inherit the association, even when its bytes are identical. The user
can withdraw an association on the Mac while the host is offline.
File associations have no version, execution, update or upload authority.

## Query a Linux device from macOS

Verify the SSH host key in Terminal first. Supply an SSH config alias, a
`user@host` destination, or an SSH URI such as `ssh://user@host:2222`. SSH uses
your normal configuration and known hosts. Use `--identity FILE` when you need
to select a local identity explicitly.

```sh
duo remote list --host linux-host --existing /home/me/bin/duo --json
duo remote check --host linux-host --manifest App/LinuxCLI/manifest.json --json
duo remote check --host fedora-host --source dnf5 --manifest App/LinuxCLI/manifest.json --json
duo remote list --host linux-host --source fingerprints --manifest App/LinuxCLI/manifest.json
duo remote sync --host linux-host --manifest App/LinuxCLI/manifest.json
```

Supply the manifest only from a trusted local checkout or a signed app's
`Contents/Resources/LinuxCLI/manifest.json`. A managed query verifies and
executes the build named by that manifest. Explicit sync installs it for the
SSH account under `~/.local/share/duo/builds/<ELF SHA-256>/duo`. A different
build can remain in its own directory for another client. Package commands
read the device's existing data. The Mac CLI defaults to APT when present
and selects DNF5 on DNF5-only hosts. Use `--source` to choose explicitly.
Managed selection uses the kernel, `getconf LONG_BIT` and the ELF header of
`/bin/sh` read with `od`. A package manager is not required for this step.

In the Mac workbench, open **Remote** and choose **Add Host…** for the first host.
Add further hosts in **Settings → Accounts → Remote Hosts**.
Choose a literal Host alias from `~/.ssh/config` or enter a destination manually.
Verify its SSH host key in Terminal, then use **Test Connection** to check
Linux and the bundled CLI before saving. If prompted, use **Install Remote CLI**,
**Update Remote CLI** or **Repair Remote CLI** and confirm the destination.
The copy is immediate even if you later cancel the host form. Checks alone
never upload a CLI. Another build can remain installed alongside this build.
With multiple hosts, the filter beside search offers **All Hosts**, individual
hosts and **Manage Hosts…**. The **APT** and **DNF** groups show installed versions and
available updates together. A manual refresh from the menu bar checks all
configured hosts regardless of the current filter, using one SSH connection
per host. Each query publishes when it completes. Failed and canceled package
manager queries retain their last successful result during the app session.
The app's **Check frequency** also schedules remote **Updates** checks while the
workbench is closed. **Only when I check** leaves Remote refreshes manual.

The workbench requires the `manualOnly` capability added in 0.3.0. It passes
`--manual-only` as the last argument to both operations. For APT the Linux CLI reads
`apt-mark showauto` locally and excludes automatic packages before candidate
selection and transmission. Counts, search and update completeness refer to
that scope. A failed mark query fails the read. Standalone `duo list` and
`duo check` still include dependencies by default. Use `duo check --manual-only`
to reproduce the workbench scope. The APT info button shows manager paths
after a successful manual refresh when available.

### Bundled release inventory

On supported hosts a manual refresh also lists exact matches under the SSH
account's `~/.local/bin`. The **CLI** group shows the release name, version,
architecture and publisher, even when the file has been renamed. Copy numbers
distinguish separate files. The installer is unknown. These rows offer no
update action. If a manual inventory fails, its old rows are cleared. A failed
manager query does not erase a successful inventory, or vice versa.

The Mac CLI requests this source only with `remote list --source fingerprints`.
Saving a host, checking a connection, syncing a build or running a scheduled
package check never asks Linux for a fingerprint list. The default Mac CLI
selection continues to use package managers.

The bundled catalog is the default. The Mac sends the complete Linux
index over SSH on each inventory request.
The Mac CLI and the Linux probe never fetch a catalog. The app's optional
[signed catalog](../scripts/cli-catalog/README.md) is off by default.
This development branch has no configured distribution URL. The rehearsal
file is packaged only in the acceptance fixture.

For the bundled fallback, keep `fingerprints-r4.json` beside the manifest
when using `--manifest`. With `--existing`, the Mac CLI looks for the
matching index in DuoUpdater.app
under `/Applications`, then `~/Applications`. If neither copy has a matching
index, use `--manifest` as shown above. When no trusted index is available,
the fingerprint inventory fails independently of package manager queries.

### Shared APT query snapshots

For a managed build that advertises `queryCache`, the Mac client requests a cache
with `--cache` after the schema. The remote CLI keeps separate snapshots per source, schema, operation and scope
in the SSH account's private directory next to that build's executable. Concurrent
queries reuse a snapshot when the effective APT configuration, dpkg state and
relevant APT files agree. A repository reaching `Valid-Until` invalidates a
cached check. Manual-only snapshots also fingerprint the automatic installation marks. Cache hits keep the original `checkedAt`. Older builds, ordinary
standalone commands and managed installs without a writable cache use live reads.
A check also uses a live read when APT gives `apt-get` or `apt-cache` its own
path overrides.

### Bundling a verified build

`App/LinuxCLI` is an Xcode folder resource covered by the app signature. The bundled manifest identifies each executable by digest.
For a release, use the verified Linux CLI workflow artifacts,
replace the selected archives and update their manifest entries together.
Record the ABI, product version, channel and source commit, and compute
`size` and `sha256` over the extracted ELF. The App channel and remote CLI
release channel are independent. Stable and nightly can initially share this
verified stable bundle, and each app uses the manifest packaged with that app.
