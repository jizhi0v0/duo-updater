# PicList

## Installed copies

The direct app uses `com.kuingsmile.piclist`.

[PicList](https://github.com/Kuingsmile/PicList) is an independent fork of PicGo.
Only the PicList host is eligible. The four Electron helpers cannot update independently.
Version 1.0.0 used the current ID but lacked a Team and failed strict verification.
It can detect newer releases. A manual install is required to move to the Developer ID build.
The 1.9.4, 3.6.1 and 3.7.0 bundles share a Team and require macOS 10.13, 12.0 and 13.0 respectively.
Their build numbers match their short versions.

The 1.9.4 Electron source pointed to S3. The 3.6.1 `app-update.yml` specifies
`Kuingsmile/PicList` on GitHub, and `feed-discover` reported `electronProviderNeedsConstruction`.
The 92 releases examined showed no prerelease track. The rule selects the arm64 PicList DMG
from stable numeric `v` tags. It rejects Intel packages, sidecars and portable archives.
The [portable updater](https://github.com/Kuingsmile/PicList/blob/dev/src/main/utils/portableUpdate.ts) is Windows-only.

## Installation and monitoring

Duo normally downloads the public DMG without using an Electron blockmap.
The installed manifest names the cache `piclist-updater`. The shared `SelfUpdaterStash` logic
can inspect a completed download in `piclist-updater/pending` with `update-info.json`,
cache ownership, version and SHA-512 checks. No cached installer was supplied for the test.

Nightly checks cover `github:Kuingsmile/PicList:stable`, `install:github:Kuingsmile/PicList:stable`
and `changelog:com.kuingsmile.piclist:stable`. The changelog skips the download matrix by
section title and preserves the release’s English and Chinese changes.

## 历史与实测

Checked the [official releases](https://github.com/Kuingsmile/PicList/releases) on 2026-12-13 and 2026-12-14.
Both 3.6.1 and 3.7.0 passed strict code signing and notarization checks with Team `GDW4YTJP22`.
The [3.7.0 disk image](https://github.com/Kuingsmile/PicList/releases/download/v3.7.0/PicList-3.7.0-arm64.dmg) matched
the published SHA-256 digest `8f55bf1a5df1d039e495dadae691cb0e10c3e90983e692da2858bd07eec101d8`.

## Changelog

On the original 3.6.1 DMG, `channel-verify --expect stable` selected 3.7.0.

```text
changelog pane  recipe changelog:com.kuingsmile.piclist:stable: 40 entries; newest 3.7.0: 100 items, headings ["⚠️ Important Changes", "🖼️ Gallery and Image Processing", "☁️ Cloud Management", "🎨 UI and Interaction", "🌐 Services and Updates", "🚀 Performance", "📤 Uploads, Gallery, and Settings", "☁️ Cloud Management", "🌐 Server and API", "⚠️ 重要变更", "🖼️ 相册与图片处理", "☁️ 云端管理", "🎨 界面与交互", "🌐 服务与更新", "🚀 性能优化", "📤 上传、相册与设置", "☁️ 云端管理", "🌐 服务端与接口"]; first items ["Updated runtime and build dependencies. ", "Upgraded gallery sync to the `v2` format", "Restored the built-in local file server "]
```

## VM upgrades

The signed Release CLI updated 3.6.1 → 3.7.0 in an Apple Silicon macOS 27.2 VM on 2026-12-14.
The closed copy stayed closed, and `duo check` changed from update available to up to date.
The second run began with the original release running. `duo restart` replaced the process.
The new version stayed running for ten seconds. Both installs changed the inode, saved a backup
and passed strict code signing and notarization checks. No new installer appeared in the
inspected cache or application support folders during the running test.
Each upgrade downloaded 172,224,409 bytes.
