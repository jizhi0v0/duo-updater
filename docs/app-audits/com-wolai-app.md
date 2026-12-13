# wolai (我来 wolai)

## Coverage

The [publisher](https://www.wolai.com/downloads) and [Homebrew](https://formulae.brew.sh/cask/wolai) both offer a Mac build. The direct arm64 app uses bundle ID `com.wolai.app` and Team ID `VVFT9HB8RN`. Homebrew manages its own installations. No separate stable downloads by license or macOS version were found. Version 1.3.7 requires macOS 10.13 or later.

## Detection and one-click installation

The embedded `app-update.yml` points to `https://cdn.wostatic.cn/dist/installers/` without a custom channel. Duo’s Electron source reads [latest-mac.yml](https://cdn.wostatic.cn/dist/installers/latest-mac.yml) and compares the release version. The manifest lists ZIPs and DMGs for multiple architectures. Duo selects the full arm64 ZIP and its SHA-512. No delta entry was observed.

## Changelog

The stable manifest supplied no release notes. No public history mapped to the Mac client’s versions was found.

`changelog pane  none — the pane says there are no release notes`

## Historical beta

The [beta manifest](https://cdn.wostatic.cn/dist/installers/beta-mac.yml) remains at 1.2.8-beta.2, released on 2023-10-17. Its universal ZIP contains the same bundle ID as the stable build. The short version retains `-beta.2`, and `app-update.yml` explicitly sets `channel: beta`. Each track uses its own manifest. The stable build omits the channel, so monitoring uses the default `latest`.

## Package and VM checks

On 2026-12-13, an Apple Silicon VM running macOS 27.2 verified the universal beta 1.2.8-beta.2 DMG and the stable arm64 1.3.7 DMG (build 1.3.7.261123438). They had the same team and passed signature and notarization checks. For the beta, `channel-verify --expect beta` selected the universal ZIP on the same track and reported it as current. Its changelog pane was empty.

Stable 1.2.8 (build 1.2.8.231019589) used the same team and passed strict signature and notarization checks. It detected 1.3.7 and selected `wolai-1.3.7-arm64-mac.zip` on the stable track.

The [website download configuration](https://cdn.wostatic.cn/dist/installers/electron-versions.json) listed Mac version 1.3.5. The stable app’s own manifest listed 1.3.7 with `stagingPercentage: 0`. Duo reads the public version without determining eligibility for a staged rollout.

In the VM, `duo install` upgraded the [arm64 1.3.5 DMG](https://cdn.wostatic.cn/dist/installers/wolai-1.3.5-arm64.dmg) (build 1.3.5.261111517) to 1.3.7 with the app closed and running. Both runs backed up 1.3.5, verified the new signature and notarization and reported the current version. The closed test left the app closed. The running test used `duo restart` to replace PID 17065 with 17182. A spot check of newly created support and cache directories found no staged installer. Signed-in collaboration features were outside the test scope.

## Nightly monitoring

`AuditedUpdateFeeds` registers `electron:com.wolai.app:stable` and `electron:com.wolai.app:beta`. The command `duo verify-install --full --only com.wolai.app` exercises `install:electron:com.wolai.app:stable` and `install:electron:com.wolai.app:beta`.

Both full checks passed. The stable ZIP was 85,231,101 bytes and the beta ZIP was 158,804,673 bytes. Both matched the expected identity and team.

## Reproduction

On the old copy, `feed-discover` reports `electronVersionMismatch` because the manifest lists only the newest release. Verify the upgrade using the full detection and installation sequence.

Copy the stable app to `/Applications` in an isolated Apple Silicon VM. Check the manifest and download with `channel-verify <app-path> --expect stable`, then run `duo install com.wolai.app --yes --json`. For a running app, run `duo restart com.wolai.app` and confirm that the old process exits. Check the resulting version and backup with `duo check com.wolai.app --all --json` and `duo backups --json`. Check the beta separately with `--expect beta`.
