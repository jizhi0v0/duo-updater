# MusicFree

## Installed copies

Bundle ID `fun.upup.musicfree`. The current [arm64 disk image](https://github.com/maotoumao/MusicFreeDesktop/releases/download/v1.0.1/MusicFree-1.0.1-darwin-arm64.dmg) requires macOS 13.0. The app has an ad hoc signature and no Team ID. Its signing identifier matches its bundle ID.

The [update dialog](https://github.com/maotoumao/MusicFreeDesktop/blob/v1.0.1/src/renderer/mainWindow/components/business/modals/UpdateModal/index.tsx) opens an external download link. Its skip control stores a version only. The [release metadata](https://github.com/maotoumao/MusicFreeDesktop/blob/v1.0.1/release/version.json) links to the official site and GitHub. Deferred updates use the release page.

The 0.0.2 and 1.0.0-beta.4 bundles share the present ID. Both failed strict verification, with signing identifiers Electron and com.github.Electron respectively. The current and previous stable packages pass strict verification. The four Electron helpers are internal processes. There was no separate login item, resident helper or embedded Electron updater config. Only the Apple Silicon DMG on a stable tag is eligible. Exclude x64, legacy and prerelease images.

The beta track follows the installed `-beta.N` suffix and reads the release list. It accepts a higher stable successor, keeps release notes for beta and stable versions and allows manual installation only. The oldest alpha tag had no Mac package.

## Detection and installation

Read the [GitHub release](https://api.github.com/repos/maotoumao/MusicFreeDesktop/releases/latest) and compare marketing versions. Rank eligible releases by version on list fallback. The digest-only setting must be enabled. The installer verifies the GitHub asset SHA-256, bundle ID, version and strict signature. It refuses to replace an existing Developer ID signature with an ad hoc one. Gatekeeper independently rejects the unnotarized application.

| Check | Client or publisher | Duo |
| --- | --- | --- |
| Delta updates | The client links to a full package or checks the publisher’s update service. No applicable Mac delta was observed. | Download the full DMG. |
| Staged packages | No completed package with reusable proof was found. | Download and verify a fresh copy. |

## Changelog

Parse the [published release notes](https://github.com/maotoumao/MusicFreeDesktop/releases/tag/v1.0.1) as structured Markdown, filtering tags for the installed product and track.

`changelog pane  recipe changelog:fun.upup.musicfree:stable: 9 entries; newest 1.0.1: 42 items, headings ["新增", "变更", "修复", "Added", "Changed", "Fixed"]; first items ["全屏播放器的歌词面板和桌面歌词窗口支持逐字高亮。桌面歌词新增「未播放颜色」，可单", "插件提供音译时，可显示在原文上方，默认关闭；全屏播放器和桌面歌词各有独立开关。", "伴唱（和声）行仅在全屏歌词面板显示，字更小、颜色更淡。"]`

The unlaunched 1.0.0-beta.4 bundle resolved the stable successor 1.0.1 on the beta track.

`changelog pane  recipe changelog:fun.upup.musicfree:beta: 13 entries; newest 1.0.1: 42 items, headings ["新增", "变更", "修复", "Added", "Changed", "Fixed"]; first items ["全屏播放器的歌词面板和桌面歌词窗口支持逐字高亮。桌面歌词新增「未播放颜色」，可单", "插件提供音译时，可显示在原文上方，默认关闭；全屏播放器和桌面歌词各有独立开关。", "伴唱（和声）行仅在全屏歌词面板显示，字更小、颜色更淡。"]`

## Nightly coverage

`github:maotoumao/MusicFreeDesktop:stable`, `install:github:maotoumao/MusicFreeDesktop:stable`, `changelog:fun.upup.musicfree:stable`, `github:maotoumao/MusicFreeDesktop:beta`, `changelog:fun.upup.musicfree:beta`. Current DMG size is 121,958,388 bytes. The GitHub SHA-256 is `98aa90972411c453d32ae77057e3d974ffc886f30e3bff754dd6c8cb1e22acf9`.

## 历史与实测

On 2026-12-14, compared [1.0.0](https://github.com/maotoumao/MusicFreeDesktop/releases/tag/v1.0.0) (build 1.0.0) and [1.0.1](https://github.com/maotoumao/MusicFreeDesktop/releases/tag/v1.0.1) (build 1.0.1) on Apple Silicon. The installer uses GitHub.

## Reproduction

In an isolated Apple Silicon macOS VM, run `channel-verify` on each official image. Copy the older release, check it with `duo check fun.upup.musicfree`, then run `duo install fun.upup.musicfree --yes` with the app closed and again from a fresh running copy. Check both version fields, the signature, the backup and the post-install status.
