# Installer safety, digests & recipe capabilities

Read this reference during Phase 3⅞–Phase 4 before wiring one-click installs,
digests, or declaring a vendor capability unsupported.

## 1. Signed package version consistency (`requiresExactPackageVersion`)

Code-signature verification proves the download is a real notarized build from
the right Team ID — **not** that it carries the version the probe advertised.
Rolling DMGs, CDN edge copies, or download pages that update ahead of CDN
uploads can serve an **older** official signed bundle under a newer advertised
version.

- Whenever the download URL is fixed/rolling, scraped from a download page, or
  comes from an enclosure/tag that can lag the advertised release, enforce exact
  signed package version agreement (`requiresExactPackageVersion` in
  `VendorProbeSource` / `GitHubReleasesSource`, checked by
  `VendorInstaller.verifyOfferedPackageVersion`).
- Add a regression test feeding an **older signed official bundle** (same
  bundle ID & Team ID, previous version) and assert it throws
  `packageVersionMismatch`.

## 2. Published digest (`checksumPattern` + `checksumFormat`)

Scan the full probe body for `sha256`, `sha256hash`, `sha512`, `hash_sha256`,
`checksum`, `Hash`. Supported formats: `.sha256Hex` (case-insensitive) and
`.sha512Base64` (default). Hex SHA-512, MD5, and SHA-1 are unsupported.

- **Byte-check a real download before wiring.** Field names do not prove which
  file was hashed: Signal's CDN staples the DMG after hashing; Granola's
  `sha512` is the ZIP's while one-click installs the DMG; WorkBuddy's
  `sha256hash` sits next to a `.zip` URL but hashes the `.dmg`. On mismatch,
  do **not** wire it — record both digests and sizes in the audit's 一键安装
  section.
- **Bind the digest to the resolved version and file**, never "first digest in
  body":
  - In multi-version manifests (e.g. `latest-mac.yml` listing older DMGs first),
    use the `{version}` placeholder in `checksumPattern` (escaped as literal
    text by `VendorProbeSource`) so the digest must belong to the advertised
    version.
  - In multi-object JSON (arches, DMG next to ZIP, Linux blocks), use an
    object-scoped tempered pattern:
    `\A(?:(?!<file>)[\s\S])*?\{(?=[^{}]*<file>)[^{}]*?"<key>"\s*:\s*"([0-9a-f]{64})"`
- **One capture group only** (`extractVersion` joins multiple groups with `.`).
- **Same body as URL:** avoid pairing a body digest with `.redirect` install
  URLs on fast-moving channels (the redirect can advance ahead of the digest).
- **GitHub releases** pass asset `digest` automatically; no per-rule pattern is
  needed.
- **Audit evidence:** record `shasum` == captured digest, and test both match
  and one-flipped-byte `checksumMismatch` (delete temporary test scripts
  afterward).

## 3. PKG script safety & large-archive limits

- **`.pkg` installers (`kind: .pkg`):**
  - Run `.agents/skills/coverage-discovery/scripts/check-bundle.sh <file.pkg>`
    (never execute the package).
  - Verify `pkgutil --check-signature` and `spctl -a -vv -t install`. An
    unsigned PKG rejected by Gatekeeper stays **detection-only** (manual link
    to the vendor site).
  - **Audit `preinstall` / `postinstall` scripts** before allowing installer
    handoff. If a script attempts dangerous actions (editing user TCC databases
    for camera/microphone, killing unrelated apps, unwanted global persistence),
    keep the app detection-only and record the script evidence (360 Browser).
  - Conversely, any app that installs components outside its `.app` bundle
    (`LaunchDaemons`, `LaunchAgents`, `PrivilegedHelperTools`, system
    extensions) **must** use `kind: .pkg` or remain detection-only — never swap
    only the `.app` from a `.dmg`/`.zip`.
- **Large archives (`>500 MB`):**
  - The default `ditto` unpack timeout is **300 seconds**. `check-bundle.sh`
    flags archives `>=500 MB`. Measure actual mount + copy duration in the VM
    and verify `duo verify-install --full` completes cleanly before merging
    (WPS Office 1.02 GB DMG timed out at 300s in nightly runs).

## 4. Nested helpers, cross-version boundaries & in-bundle user data

- Check `nested` and `component` lines from `check-bundle.sh`.
- `AppRestarter` only restarts `.regular` nested apps; resident `LSUIElement`
  helpers keep running old code after a bundle swap. If a login-item agent
  must restart after swap, wire `loginItemAgentRestarts` (Secretive's
  `SecretAgent`). `LSBackgroundOnly` one-shot launchers are safe.
- **Cross-version helper protocol boundaries:** if older running copies cannot
  safely cross a helper protocol change (DeskPort `< 0.4.5`), gate running
  copies to quit first and withhold privileged swaps.
- **In-bundle or aliased user data:** if an app can store portable data or
  APFS aliases inside `.app` (Wox), protect that data during both update and
  rollback, or gate portable copies to manual update.

## 5. Rollout allocation vs. track newest (HARD RULE)

For every recipe, state explicitly in the audit's 一键安装 section:

> Does this read **the newest build published on the track**, **a manually
> downloadable public GA**, or **the build allocated to this machine**?

| Calibration | What the recipe reads | Ahead of allocation? |
|---|---|---|
| ChatGPT | track named by `plan_type` | no |
| Claude `/latest` | public GA downloadable by hand from vendor site | no |
| Claude `squirrel/update?device_id=` | build allocated to this machine | no |
| CapCut beta | newest build on beta track (no manual site link) | **yes — must justify** |

Reading "track newest" ahead of staged rollout is never the default; argue why
it is acceptable in the audit (and read a precedent recipe's comment before
citing it).

## 6. Capabilities recipes already express

Check `VendorProbeRecipe.swift` / `GitHubReleasesSource.swift` before writing
「不可行」:

| Field | Use when |
|---|---|
| `versionIsBuild` / `buildNamespace` | endpoint publishes `CFBundleVersion` or vendor BuildID instead of marketing string |
| `displayVersionPattern` | compared value is a build id and a human version exists to display |
| `publishedAtPattern` | entry carries its own release date |
| `minimumSystemVersionPattern` / `maximumSystemVersionPattern` | per-release macOS window in the feed (never freeze moving bounds in `hostRequirement`) |
| `hostRequirement` (`minimumSystemVersion`, `exactSystemMajor`, `architectures`) | static per-generation floor or exact macOS major series (OnyX) |
| `selectHighest` / `selectsHighestPublishedBuild` | non-newest-first feeds, or notes published ahead of downloadable artifacts |
| `entryStartPattern` | multi-entry feed where version/URL/date must stay within one entry |
| `channel` / `variant` | non-stable track or multiple endpoints per channel |
| `installedVersionPattern` | recipe scoped to one installed major/series (separate paid major or legacy edition) |
| `buildLineage` / `headBuildPattern` | commit-hash versions ordered by published release history or frozen marketing version |
| `transientBodyPattern` / `trackClosedPattern` | vendor error envelope under HTTP 200 or closed track |
| `identities` / `track` | machine-ID-gated or rollout-track-selected endpoints |
| `requestBody` / `requestHeaders` / `followRedirects: false` | POST/Omaha probes, WAF headers, or `302 Location` reads |
| `install` + `ChannelProofRegistry` | one-click (`ChannelProofRegistry` required for non-stable tracks) |
| `install.checksumPattern` (`{version}`) + `checksumFormat` | body digest bound to resolved version/file |
| `GitHubReleaseRule.assetVersionPattern` | vendor respins under an old tag with a newer version in asset & bundle (Shotcut) |
| `GitHubReleaseRule.listPageSize` | non-stable track pushed past default page size by frequent stable releases |
| `OneClickGate` / `BundleIDMigration` / `.publishedDigestOnly` | edition/major gating, pre-rename bundle IDs, ad-hoc GitHub builds with digest |
| `DeltaApplier` / `VendorAppcastDeltas` / `MyGoUpdateSource` / `SelfUpdaterStash` | Sparkle/MyGo deltas, MyGo native feeds, reusing parked full downloads |
