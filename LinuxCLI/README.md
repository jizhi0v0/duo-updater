# Duo for Linux

`duo` runs on Debian and Ubuntu with the system's dpkg and APT tools.
It reads the local package database and APT indexes, including the configured
sources, architectures and pins. Both commands use APT's configured dpkg
database directory, where dpkg expects the database file to be named `status`.
Run it as a normal user.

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
| `x86_64` | `duo-linux-x86_64.tar.gz` | Debian 12/13, Ubuntu 22.04/24.04/26.04 |
| `aarch64` | `duo-linux-aarch64.tar.gz` | Debian 12/13, Ubuntu 22.04/24.04/26.04 |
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
```
