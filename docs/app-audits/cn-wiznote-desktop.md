# WizNote (为知笔记)

## Coverage

The [Mac download link](https://url.wiz.cn/u/mac64_new) on the [official site](https://www.wiz.cn/) points to the x64 disk image for WizNote Desktop. The direct build uses bundle ID `cn.wiznote.desktop` and Team ID `KCS8N3QJ92`. The [arm64 DMG on the same host](https://get.wiz.cn/x/wiznote-desktop-0.1.107-mac-arm64.dmg) is the Apple Silicon download listed by [Homebrew](https://formulae.brew.sh/cask/wiznote). Homebrew retains ownership of managed installs. The older [Qt client](https://github.com/WizTeam/WizQTClient/blob/master/build/osx/Info.plist) uses `cn.wiz.wiznoteformac` and has no migration to this Electron client.

## Detection and one-click installation

The embedded `app-update.yml` points to `https://get.wiz.cn/x/` with `channel: latest`. The [stable manifest](https://get.wiz.cn/x/latest-mac.yml) offers full x64 and arm64 ZIPs. Duo’s Electron source selects the arm64 entry and checks its SHA-512, skipping the x64 file in the top-level `path`. No separate OS tracks or delta packages were observed. The current arm64 build requires macOS 10.12 or later. The adjacent `beta-mac.yml` returned 404, and the publisher listed no public Mac beta.

## Changelog

The public manifest supplied only a release date. No public history mapped to the Mac client’s versions was found.

`changelog pane  none — the pane says there are no release notes`

## Package and VM checks

On 2026-12-13, the arm64 DMGs for 0.1.100 and 0.1.107 were tested in an Apple Silicon VM running macOS 27.2. Each had matching short and build versions. Both had the same team and passed deep strict signature and notarization checks. For 0.1.100, `channel-verify --expect stable` offered 0.1.107 and selected `wiznote-desktop-0.1.107-mac-arm64.zip`. The x64 ZIP had the same bundle ID and update URL. An x64 upgrade was not tested.

Starting from the [arm64 DMG for 0.1.106](https://get.wiz.cn/x/wiznote-desktop-0.1.106-mac-arm64.dmg), `duo install` upgraded to 0.1.107 both with the app closed and with it running. Each run backed up 0.1.106 and passed strict signature, notarization and version checks. The closed test left the app closed. In the running test, `duo restart` replaced PID 15281 with PID 15805, which stayed alive. WizNote’s update cache grew to about 96 MB, but its contents and completion marker were not confirmed. Duo downloaded both packages. Neither run showed a downgrade or competing replacement.

## Nightly monitoring

`AuditedUpdateFeeds` registers `electron:cn.wiznote.desktop:stable`. The command `duo verify-install --full --only cn.wiznote.desktop` exercises `install:electron:cn.wiznote.desktop:stable`.

The full VM check verified a 93,059,512-byte ZIP with the expected identity and team.

## Reproduction

On the old copy, `feed-discover` reports `electronVersionMismatch` because the manifest lists only the newest release. Verify the upgrade using the full detection and installation sequence.

Copy the stable app to `/Applications` in an isolated Apple Silicon VM. Check the manifest and download with `channel-verify <app-path> --expect stable`, then run `duo install cn.wiznote.desktop --yes --json`. For a running app, run `duo restart cn.wiznote.desktop` and confirm that the old process exits. Check the resulting version and backup with `duo check cn.wiznote.desktop --all --json` and `duo backups --json`.
