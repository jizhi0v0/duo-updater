# CLI release catalog

The development app ships the pinned Linux r4 index. The General setting
for automatic catalog downloads defaults to off and is disabled while the
[distribution URL](../../DuoUpdaterCore/Sources/DuoUpdaterCore/CLIIdentity/CLICatalogDistribution.swift)
is unset. There is no public upload, scheduled signing job or running feed
in this directory. The production client has no user-supplied URL or key
override. Activating a feed would require a separately reviewed build with a
release public key and a common HTTPS URL.

## Rehearse offline

The [fixture](../acceptance/cli-observations/Fixtures/rehearsal-v5.json)
contains the 231 Linux releases from r4 and the public macOS arm64 fx
0.0.12 release. It is included only in tests. Its signing key was generated
in memory and discarded. The development client contains its public key.
The original approval input can be reproduced from the fixture on macOS.

```sh
work=$(mktemp -d)
python3 - "$work/input.json" <<'PY'
import json, pathlib, sys
signed = json.loads(pathlib.Path("scripts/acceptance/cli-observations/Fixtures/rehearsal-v5.json").read_bytes())
manifest = signed["receipt"]["manifest"]
source = dict(artifacts=signed["artifacts"], revision=manifest["revision"], revoked=manifest["revoked"])
pathlib.Path(sys.argv[1]).write_text(json.dumps(source, sort_keys=True, separators=(",", ":")))
PY
swift scripts/cli-catalog/sign.swift "$work/input.json" \
    baebf1488013b61a2e39cb64d01fa51a93198a18890d808b859422f9560247be \
    --rehearse "$work/rehearsal.json"
```

Each rehearsal verifies its own signature and prints a fresh public key.
The output's manifest must match the fixture's manifest. The development
client rejects the new signature because it belongs to a different key.
Do not replace the fixture or the app's trust root as part of this check.

## Publish from a restricted signer

The input is the reviewed, complete list of public artifacts for both
platforms, a strictly increasing revision and a cumulative list of revoked
SHA-256 values. A release review checks provenance, product IDs, supported
platforms and architectures, sizes, versions and the revocation list against
the last publication. Supply its independently approved SHA-256 to
`sign.swift`. Computing the approval from the unchecked file in the signing
step would defeat the review.

The protected invocation takes the input path, approved digest, pinned
Base64 public key and an unused output path. Supply the 32-byte raw Ed25519
signing key through the protected process's standard input. Never put it
in arguments, source, a log or an artifact. The signer rejects an unexpected
key and will not overwrite an existing file. Require the app's
[reader](../../DuoUpdaterCore/Sources/DuoUpdaterCore/CLIIdentity/SignedCLICatalog.swift)
to verify the result and exercise the upgrade from the previous state in an
isolated cache before any distribution. Release signing is separate from
app code signing, vendor signatures and SSH authentication.

The receipt signs the UTF-8 bytes of `com.duoupdater.cli-catalog.v1`, a
zero byte and the canonical manifest. The manifest commits to schema,
revision, minimum reader, the revoked hashes and the SHA-256 of the
canonical array of artifacts. Objects use sorted keys, unescaped slashes
and compact JSON without a final newline. The complete envelope is capped
at 8 MiB. Only the projected Linux index has the probe's trailing LF.

## Fetch and recovery

With a configured build, opting in starts one full GET. Existing app
refreshes share the in-flight check and can retry after 24 hours in the
same process. No files, paths, hashes, host identifiers, inventory or
architecture selectors are sent. The server can observe normal connection
metadata such as source IP address and time. Cookies, stored credentials,
redirects and per-installation validators are disabled. Opting out cancels
pending work and retains verified local data.

The Mac writes a verified body and atomically publishes its signed receipt
last. A restart between those writes sees the previous committed state.
Readers apply the most recent authenticated revocations even if they fall
back to a previous body or the bundled r4 index. An unreadable or
incompatible receipt ledger disables catalog use until it can be read
safely. A failed download cannot replace a valid snapshot. A disconnected
client cannot learn new withdrawals or detect an indefinitely frozen feed.
Neither a match nor a manual association grants installation or update
rights. Linux inventory remains read-only.
