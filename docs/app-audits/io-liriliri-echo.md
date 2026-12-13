# ECHO

## Coverage

ECHO is a HarmonyOS HDC desktop tool. The [packaging configuration](https://github.com/liriliri/echo/blob/master/script/pack.mjs) uses `ECHO-latest` for arm64 macOS builds, separately from Intel. The direct build includes `app-update.yml`, but [`ECHO-latest-mac.yml`](https://release.liriliri.io/ECHO-latest-mac.yml) returned HTTP 404. The `feed-discover` result for 1.0.0 was `electronManifestUnreachable`. The [official releases](https://github.com/liriliri/echo/releases) provide a versioned arm64 DMG. The product name distinguishes it from the developer’s other tools. The four nested Electron Helper apps belong to this product.

The samples from 0.1.0 and 0.8.0 used `com.electron.echo` with signing identifier `Electron`, no Team ID and a failing strict signature check. The [package.json for 0.8.1](https://github.com/liriliri/echo/blob/v0.8.1/package.json) specifies the new ID. Duo checks the stable version and notes separately for the old ID. Moving to the new ID requires one manual installation. The signatures cannot establish a common team for `BundleIDMigration`. Digest-based updates cannot authorize a cross-ID install.

The 13 [GitHub releases](https://github.com/liriliri/echo/releases) examined included no Mac DMG marked as a prerelease. Direct installations of `io.liriliri.echo` follow the stable track. A tag must consist of `v` followed by dot-separated numbers, so beta and RC suffixes are excluded. Copies with a store receipt or an owning package manager retain their existing source priority.

## Installation and nightly monitoring

- The public stable release is independent of per-device rollout. The selected arm64 installer, `ECHO-1.0.1-mac-arm64.dmg`, requires macOS 10.15 or later.
- Both 1.0.0 and 1.0.1 had matching short and build versions. Both passed strict signature and notarization checks for Team ID `6V6J76BLR9`.
- The measured SHA-256 for 1.0.1 matched GitHub’s published digest, `e7b11e232714a5120849fb74b3eb088c34b5027bb7b2c7a14eb34aeaeba6f47b`.
- Nightly monitoring enumerates `github:liriliri/echo:stable` for versions and `install:github:liriliri/echo:stable` for installers. The `github:liriliri/echo:stable:legacy-electron` check only reads the version and never downloads a replacement.
- Duo downloads the full DMG. The release provides no delta for this path. Duo does not reuse the app’s update cache.

## 历史与实测

### Changelog

On 2026-12-13, `channel-verify --expect stable` selected GitHub for `ECHO-1.0.0-mac-arm64.dmg` and offered 1.0.1. The release notes used a plain list with no separate headings.

```text
changelog pane  source structured: 1 entries; newest 1.0.1: 1 items, headings []; first items ["修复：6.x 获取物理分辨率失败"]
```

## VM upgrade checks

On December 13–14, 2026, the signed Release CLI upgraded 1.0.0 to 1.0.1 in an Apple Silicon VM running macOS 27.2. With the app closed, `duo check` found an update and `duo install` left the app closed. A second check reported the current version.

After reinstalling and launching the older release, the running test upgraded it and replaced its process with `duo restart`. The new version was still present after ten seconds. Both runs backed up the previous copy and verified the new signature and notarization.

During the running test, the app’s cache and support directories contained no new installer larger than 8 MiB. Duo downloaded 103,606,186 bytes without reusing the Electron updater cache.
