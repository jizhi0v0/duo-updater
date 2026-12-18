# Native Shell whole-app updates

Duo reads the installed NSH runner's `Contents/Resources/nsh/assets/nsh-updater.json`.
The id and SemVer must match the scanned copy. The source runs after existing
recipes, preserving Disktree's ordinary GitHub archive, release notes and nightly
coverage. App Store and TestFlight copies stay on their own routes.

[NSH v0.10.0](https://github.com/longbridge/nsh/blob/v0.10.0/crates/nsh-updater/src/lib.rs)
supports a packaged GitHub repository or a fixed HTTPS manifest. If a public
key is present, Duo verifies the sibling `latest.json.sig` against the framed
manifest bytes before reading version, notes or assets. Custom hosts require
that key. The offer uses the full `macos-aarch64` tar.gz, its byte count and
SHA-256, and inline Markdown notes when present. Build metadata does not
advance SemVer precedence.

Developer ID installs retain the team and bundle gates. For ad-hoc copies,
a signed manifest binds the digest to the packaged key. Without a key, one-click
requires GitHub's matching release asset digest and the user's digest-only
opt-in. Failure to confirm that digest still permits detection. An NSH manifest
cannot authorize changing the bundle ID in Duo.

The packaged configuration does not reveal an app's runtime URL or selected
named channel. Duo skips these configurations. Standalone Rust apps without
packaged configuration, TSX OTA and separate localized notes files
are outside this route.

## Incremental updates

For Developer ID installs and signed NSH manifests on ad-hoc installs, Duo
selects a smaller patch for the installed SemVer. It uses libzstd in process.
The old bundle is serialized in byte order as the NSH GNU tar prefix. The
three SHA-256 checks cover the patch, the installed prefix and the reconstructed
uncompressed tar. Extraction and the usual bundle checks follow. GitHub
digest-only installs still require the original full asset.

Missing (HTTP 404/410) or corrupt patches and changed baseline contents go
through the coordinator's single full retry. A changed feed or installed
version invalidates the offer on both paths. Cancellation does not trigger
a retry. The one-shot implementation falls back for GNU long-name extensions,
missing zstd content sizes and inputs or output larger than 256 MiB each.

## Monitoring

The audited feed inventory supports Sparkle and Electron. A generic NSH feed
depends on the installed bundle and key. The known public example Disktree
already has a dedicated GitHub rule and the generated demo uses a local fixture.
Neither supplies a public app relying on this fallback for nightly checks.
RecipeHealth records feed failures on machines that encounter the source.

## Local verification on Apple Silicon, 2026-12-18

- Built Demo 1.0.0 (build 1) and 1.1.0 (build 2) with the official
  v0.10.0 CLI, `nsh package --target macos --sign -`. Used a disposable
  key and `nsh update-manifest`. Replayed the generated manifest and signature
  through URLProtocol. The scanner identified NSH, the source returned one
  changelog entry, and the installer rejected a same-size single-byte change
  before extraction, leaving 1.0.0 intact. Applying the original 9,045,296-byte
  archive with digest-only installs disabled produced 1.1.0 on disk.
- Scanned an isolated copy of huacnlee/disktree 0.1.7, explicitly selected
  NSH from the production stack to exercise the fallback, fetched the live
  GitHub manifest and matching GitHub asset digest, then downloaded and
  applied the 14,067,665-byte updater archive with digest-only allowed.
  A new scan read 0.2.1. Both updated copies passed deep strict codesign
  verification. These runs used the Core APIs without launching either app.
- The real copies were ad-hoc signed. The Developer ID path and the menu-bar
  UI were not exercised with a real NSH application.

### Delta verification

Using the same two ad-hoc Demo archives, generated a signed manifest and
patch with `nsh update-manifest --previous`. Replayed the signed responses
and pointed the artifact downloads at a loopback server. Ran the vendor
route through InstallCoordinator with digest-only installs disabled.

| Starting copy or response | Requests | Bytes downloaded | Used delta | Installed |
| --- | ---: | ---: | --- | --- |
| Unmodified 1.0.0 | 1 | 2,877 | yes | 1.1.0 |
| Same-size single-byte patch corruption | 2 | 9,048,173 | no | 1.1.0 |
| Extra file in the installed bundle | 2 | 9,048,173 | no | 1.1.0 |
| Patch unavailable (404) | 2 | 9,045,296 | no | 1.1.0 |

All four final copies passed deep strict signature verification. The small
permanent test vector was generated separately by the official CLI from a
synthetic three-member tree and includes a symlink.
