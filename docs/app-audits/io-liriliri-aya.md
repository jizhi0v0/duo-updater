# AYA

## Coverage

AYA is an Android ADB desktop tool. The [packaging configuration](https://github.com/liriliri/aya/blob/master/script/pack.mjs) uses `AYA-latest` for arm64 macOS builds, separately from Intel. The direct build includes `app-update.yml`, but [`AYA-latest-mac.yml`](https://release.liriliri.io/AYA-latest-mac.yml) returned HTTP 404. The `feed-discover` result for 1.14.1 was `electronManifestUnreachable`. The [official releases](https://github.com/liriliri/aya/releases) provide a versioned arm64 DMG. The product name distinguishes it from the developer’s other tools. The four nested Electron Helper apps belong to this product.

The samples from 0.1.0 and 1.12.1 used `com.electron.aya` with signing identifier `Electron`, no Team ID and a failing strict signature check. The [package.json for 1.12.2](https://github.com/liriliri/aya/blob/v1.12.2/package.json) specifies the new ID. Duo checks the stable version and notes separately for the old ID. Moving to the new ID requires one manual installation. The signatures cannot establish a common team for `BundleIDMigration`. Digest-based updates cannot authorize a cross-ID install.

The 31 [GitHub releases](https://github.com/liriliri/aya/releases) examined included no Mac DMG marked as a prerelease. Direct installations of `io.liriliri.aya` follow the stable track. A tag must consist of `v` followed by dot-separated numbers, so beta and RC suffixes are excluded. Copies with a store receipt or an owning package manager retain their existing source priority.

## Installation and nightly monitoring

- The public stable release is independent of per-device rollout. The selected arm64 installer, `AYA-1.14.2-mac-arm64.dmg`, requires macOS 10.15 or later.
- Both 1.14.1 and 1.14.2 had matching short and build versions. Both passed strict signature and notarization checks for Team ID `6V6J76BLR9`.
- The measured SHA-256 for 1.14.2 matched GitHub’s published digest, `44343bea5e4bcbba09deae815698765a7831bfcde358bf6a32a5f5162619577d`.
- Nightly monitoring enumerates `github:liriliri/aya:stable` for versions and `install:github:liriliri/aya:stable` for installers. The `github:liriliri/aya:stable:legacy-electron` check only reads the version and never downloads a replacement.
- Duo downloads the full DMG. The release provides no delta for this path. Duo does not reuse the app’s update cache.

## 历史与实测

### Changelog

On 2026-12-13, `channel-verify --expect stable` selected GitHub for `AYA-1.14.1-mac-arm64.dmg` and offered 1.14.2. The release notes used a plain list with no separate headings.

```text
changelog pane  source structured: 1 entries; newest 1.14.2: 1 items, headings []; first items ["fix: application icon display error #151"]
```

## VM upgrade checks

On December 13–14, 2026, the signed Release CLI upgraded 1.14.1 to 1.14.2 in an Apple Silicon VM running macOS 27.2. With the app closed, `duo check` found an update and `duo install` left the app closed. A second check reported the current version.

After reinstalling and launching the older release, the running test upgraded it and replaced its process with `duo restart`. The new version was still present after ten seconds. Both runs backed up the previous copy and verified the new signature and notarization.

During the running test, the app’s cache and support directories contained no new installer larger than 8 MiB. Duo downloaded 111,093,866 bytes without reusing the Electron updater cache.
