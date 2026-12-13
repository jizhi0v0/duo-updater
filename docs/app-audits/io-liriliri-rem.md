# REM

## Coverage

REM is a desktop tool for Rclone. The [packaging configuration](https://github.com/liriliri/rem/blob/master/script/pack.mjs) uses `REM-latest` for arm64 macOS builds, separately from Intel. The direct build includes `app-update.yml`, but [`REM-latest-mac.yml`](https://release.liriliri.io/REM-latest-mac.yml) returned HTTP 404. The `feed-discover` result for 1.4.0 was `electronManifestUnreachable`. The [official releases](https://github.com/liriliri/rem/releases) provide a versioned arm64 DMG. The product name distinguishes it from the developer’s other tools. The four nested Electron Helper apps belong to this product.

The sample from 0.1.0 used `com.electron.rem` with signing identifier `Electron`, no Team ID and a failing strict signature check. Release 0.9.0 already carried the current ID and team and passed strict signature and notarization checks. The [package.json for 0.10.0](https://github.com/liriliri/rem/blob/v0.10.0/package.json) specifies the new ID. Duo checks the stable version and notes separately for the old ID. Moving to the new ID requires one manual installation. The signatures cannot establish a common team for `BundleIDMigration`. Digest-based updates cannot authorize a cross-ID install.

The 17 [GitHub releases](https://github.com/liriliri/rem/releases) examined included no Mac DMG marked as a prerelease. Direct installations of `io.liriliri.rem` follow the stable track. A tag must consist of `v` followed by dot-separated numbers, so beta and RC suffixes are excluded. Copies with a store receipt or an owning package manager retain their existing source priority.

## Installation and nightly monitoring

- The public stable release is independent of per-device rollout. The selected arm64 installer, `REM-1.5.0-mac-arm64.dmg`, requires macOS 11.0 or later. The previous release required macOS 10.15.
- Both 1.4.0 and 1.5.0 had matching short and build versions. Both passed strict signature and notarization checks for Team ID `6V6J76BLR9`.
- The measured SHA-256 for 1.5.0 matched GitHub’s published digest, `4ab4fe6fc837a624697c2294625def9b56d3620da0df04ff7a090fcda22412d1`.
- Nightly monitoring enumerates `github:liriliri/rem:stable` for versions and `install:github:liriliri/rem:stable` for installers. The `github:liriliri/rem:stable:legacy-electron` check only reads the version and never downloads a replacement.
- Duo downloads the full DMG. The release provides no delta for this path. Duo does not reuse the app’s update cache.

## 历史与实测

### Changelog

On 2026-12-13, `channel-verify --expect stable` selected GitHub for `REM-1.4.0-mac-arm64.dmg` and offered 1.5.0. The release notes used a plain list with no separate headings.

```text
changelog pane  source structured: 1 entries; newest 1.5.0: 1 items, headings []; first items ["feat: multiple selections"]
```

## VM upgrade checks

On December 13–14, 2026, the signed Release CLI upgraded 1.4.0 to 1.5.0 in an Apple Silicon VM running macOS 27.2. With the app closed, `duo check` found an update and `duo install` left the app closed. A second check reported the current version.

After reinstalling and launching the older release, the running test upgraded it and replaced its process with `duo restart`. The new version was still present after ten seconds. Both runs backed up the previous copy and verified the new signature and notarization.

During the running test, the app’s cache and support directories contained no new installer larger than 8 MiB. Duo downloaded 128,237,338 bytes without reusing the Electron updater cache.
