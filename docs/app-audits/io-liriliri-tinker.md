# TINKER

## Coverage

TINKER is a desktop toolbox. The [packaging configuration](https://github.com/liriliri/tinker/blob/master/script/pack.mjs) uses `TINKER-latest` for arm64 macOS builds, separately from Intel. The direct build includes `app-update.yml`, but [`TINKER-latest-mac.yml`](https://release.liriliri.io/TINKER-latest-mac.yml) returned HTTP 404. The `feed-discover` result for 3.6.0 was `electronManifestUnreachable`. The [official releases](https://github.com/liriliri/tinker/releases) provide a versioned arm64 DMG. The product name distinguishes it from the developer’s other tools. The four nested Electron Helper apps belong to this product.

The earliest sampled release, 0.1.0, already used the current bundle ID and team. It passed strict signature and notarization checks.

The 65 [GitHub releases](https://github.com/liriliri/tinker/releases) examined included no Mac DMG marked as a prerelease. Direct installations of `io.liriliri.tinker` follow the stable track. A tag must consist of `v` followed by dot-separated numbers, so beta and RC suffixes are excluded. Copies with a store receipt or an owning package manager retain their existing source priority.

## Installation and nightly monitoring

- The public stable release is independent of per-device rollout. The selected arm64 installer, `TINKER-3.7.0-mac-arm64.dmg`, requires macOS 10.13 or later.
- Both 3.6.0 and 3.7.0 had matching short and build versions. Both passed strict signature and notarization checks for Team ID `6V6J76BLR9`.
- The measured SHA-256 for 3.7.0 matched GitHub’s published digest, `465c662732d1384401f1634c21ec55b6376edec04cd815a22c5a5b6cadb6c38a`.
- Nightly monitoring enumerates `github:liriliri/tinker:stable` for versions and `install:github:liriliri/tinker:stable` for installers.
- Duo downloads the full DMG. The release provides no delta for this path. Duo does not reuse the app’s update cache.

## 历史与实测

### Changelog

On 2026-12-13, `channel-verify --expect stable` selected GitHub for `TINKER-3.6.0-mac-arm64.dmg` and offered 3.7.0. The release notes used a plain list with no separate headings.

```text
changelog pane  source structured: 1 entries; newest 3.7.0: 3 items, headings []; first items ["feat: add icon maker", "feat: improve ai provider configuration", "feat: appimage support"]
```

## VM upgrade checks

On December 13–14, 2026, the signed Release CLI upgraded 3.6.0 to 3.7.0 in an Apple Silicon VM running macOS 27.2. With the app closed, `duo check` found an update and `duo install` left the app closed. A second check reported the current version.

After reinstalling and launching the older release, the running test upgraded it and replaced its process with `duo restart`. The new version was still present after ten seconds. Both runs backed up the previous copy and verified the new signature and notarization.

During the running test, the app’s cache and support directories contained no new installer larger than 8 MiB. Duo downloaded 142,044,648 bytes without reusing the Electron updater cache.
