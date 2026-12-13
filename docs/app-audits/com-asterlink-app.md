# AsterLink (文析助手)

## Installed copies

Bundle ID `com.asterlink.app`. The current [arm64 disk image](https://github.com/z7786/wenxi/releases/download/v2.6.0%2B260/asterlink-2.6.0%2B260-macos-arm64-test.dmg) requires macOS 11.0. The app has an ad hoc signature and no Team ID. Its signing identifier matches its bundle ID.

The official 2.2.0 package also used `com.asterlink.app`. None of the three declared a Sparkle URL. The Homebrew cask list and the Chinese Mac App Store lookup did not yield a separate desktop edition. Store receipts and package manager ownership keep their normal routes.

The [vendor](https://github.com/z7786/wenxi) labels the Mac build a test release. Its regular GitHub tags publish a single Mac track with a `-test.dmg` suffix. The [built-in checker](https://github.com/z7786/wenxi/blob/main/lib/data/github_update_service.dart) reads the latest GitHub release but [rejects those test assets](https://github.com/z7786/wenxi/blob/v2.4.5%2B245/lib/domain/github_update.dart#L217-L220). When installation is deferred, Duo links directly to the release page.

Read the marketing version from `v2.6.0+260`. The suffix identifies build 260. Select only the arm64 Mac test image and reject x64, ZIP and non-test assets.

## Detection and installation

Read the [GitHub release](https://api.github.com/repos/z7786/wenxi/releases/latest) and compare marketing versions. Rank eligible releases by version on list fallback. The digest-only setting must be enabled. The installer verifies the GitHub asset SHA-256, bundle ID, version and strict signature. It refuses to replace an existing Developer ID signature with an ad hoc one. Gatekeeper independently rejects the unnotarized application.

| Check | Client or publisher | Duo |
| --- | --- | --- |
| Delta updates | The native checker skips Mac test packages. No applicable Mac delta was observed. | Download the full DMG. |
| Staged packages | No completed package with reusable proof was found. | Download and verify a fresh copy. |

## Changelog

Parse the [published release notes](https://github.com/z7786/wenxi/releases/tag/v2.6.0%2B260) as structured Markdown, filtering tags for the installed product and track.

`changelog pane  recipe changelog:com.asterlink.app:-: 11 entries; newest 2.6.0: 9 items, headings []; first items ["播放保留双指缩放，三指和四指触摸立即撤回本轮变换。播放器新增字幕文字颜色设置，同", "WebDAV 上传成功后清理 Android 文件选择器的缓存副本，失败时保留供", "收藏恢复后显示内容和分类，缺少账号的收藏可从收藏页关联后打开。"]`

## Nightly coverage

`github:z7786/wenxi:stable`, `install:github:z7786/wenxi:stable`, `changelog:com.asterlink.app:-`. Current DMG size is 49,579,912 bytes. The GitHub SHA-256 is `23979bf8f5bf98fbf97d2bd6ae91cf5093a94e40a2270f229cbef10945764d33`.

## 历史与实测

On 2026-12-14, compared [2.4.5](https://github.com/z7786/wenxi/releases/tag/v2.4.5%2B245) (build 245) and [2.6.0](https://github.com/z7786/wenxi/releases/tag/v2.6.0%2B260) (build 260) on Apple Silicon. The installer uses GitHub.

| Start | Version (build) | Install time | Download (bytes) | inode | Outcome |
| --- | --- | --- | --- | --- | --- |
| Closed | 2.4.5 (245) → 2.6.0 (260) | 0m12.370s | 49,579,912 | 1248003 → 1249753 | Stayed closed. Opt-out blocked replacement |
| Running | 2.4.5 (245) → 2.6.0 (260) | 0m39.079s | 49,579,912 | 1250808 → 1252709 | Restarted with PID 30489 → 30560 |

Both rounds detected the older release, backed it up, returned `applied=true`, passed strict signature checks and reported the new version as current. The running round used `duo restart`. Test applications and backups were removed.

## Reproduction

In an isolated Apple Silicon macOS VM, run `channel-verify` on each official image. Copy the older release, check it with `duo check com.asterlink.app`, then run `duo install com.asterlink.app --yes` with the app closed and again from a fresh running copy. Check both version fields, the signature, the backup and the post-install status.
