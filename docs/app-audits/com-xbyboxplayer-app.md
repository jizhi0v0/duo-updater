# BoxPlayer

## Installed copies

Bundle ID `com.xbyboxplayer.app`. The current [universal disk image](https://github.com/gaozhangmin/boxplayer/releases/download/v6.0.4/boxplayer-6.0.4-mac-universal.dmg) requires macOS 11.0. Developer ID Team `4KAX6MJGP6` signed both images.

The [project](https://github.com/gaozhangmin/boxplayer) publishes a direct desktop app and a separate App Store edition. The [store edition](https://apps.apple.com/app/id6739804060) uses `com.boxplayer`.

- [3.11.2](https://github.com/gaozhangmin/boxplayer/releases/tag/3.11.2) and the [3.24.41217 preview](https://github.com/gaozhangmin/boxplayer/releases/tag/v3.24.41217) were the older cloud drive client `com.alixby.app`. The Electron signature failed strict verification. No automatic cross-product migration is justified.
- [4.0.2-beta](https://github.com/gaozhangmin/boxplayer/releases/tag/v4.0.2-beta) carried BoxPlayer 4.0.0-beta with ID `com.alixby.app` and Team `4KAX6MJGP6`. Its GitHub Electron provider lacks a generic manifest URL. Recognize only 4.x versions on this ID and leave migration manual. The [4.0.5 beta](https://github.com/gaozhangmin/boxplayer/releases/tag/v4.0.5-beta) and [4.0.13](https://github.com/gaozhangmin/boxplayer/releases/tag/v4.0.13) already used `com.xbyboxplayer.app`. The retired beta builds retain their beta classification and receive a manual link to the stable successor. A matching signing Team cannot establish data compatibility with the subsequent rewrite.
- [5.0.0](https://github.com/gaozhangmin/boxplayer/releases/tag/v5.0.0) and [5.0.44](https://github.com/gaozhangmin/boxplayer/releases/tag/v5.0.44) are Electron releases with the same Team and ID as the rewritten Tauri app. Keep discovery for 5.x but leave migration to the user.
- [6.0.0](https://github.com/gaozhangmin/boxplayer/releases/tag/v6.0.0) introduced the Tauri desktop app. The [checker](https://github.com/gaozhangmin/boxplayer/blob/main/tauri-app/src-tauri/src/app_update.rs) supports Tauri updates and a GitHub fallback. Select an arm64 or universal Mac DMG and exclude x64 images and updater archives. [6.0.1](https://github.com/gaozhangmin/boxplayer/releases/tag/v6.0.1) included an arm64 image without a universal build. The release bodies place three translations under nested headings without a language delimiter. The structured notes preserve all three.

## Detection and installation

Read the [GitHub release](https://api.github.com/repos/gaozhangmin/boxplayer/releases/latest) and compare marketing versions. Rank eligible releases by version on list fallback. The installer checks the bundle ID, version and signing Team. Both direct images passed strict signature and Gatekeeper checks. The release page, image name and signed bundle must agree on the version. The changelog ranks only tags with a matching Mac image.

| Check | Client or publisher | Duo |
| --- | --- | --- |
| Delta updates | The client links to a full package or checks the publisher’s update service. No applicable Mac delta was observed. | Download the full DMG. |
| Staged packages | No completed package with reusable proof was found. | Download and verify a fresh copy. |

## Changelog

Parse the [published release notes](https://github.com/gaozhangmin/boxplayer/releases/tag/v6.0.4) as structured Markdown, filtering tags for the installed product and track.

`changelog pane  recipe changelog:com.xbyboxplayer.app:-: 39 entries; newest 6.0.4: 9 items, headings ["修复", "修復", "Fixes"]; first items ["Linux 安装包现随附完整的播放器和渲染运行库。", "修复 Ubuntu 等 X11 桌面环境中视频无法出画的问题。", "修复 Linux 通过 NFS 等远程来源播放蓝光 ISO 时花屏和时长错误的问"]`

## Nightly coverage

`github:gaozhangmin/boxplayer:stable`, `install:github:gaozhangmin/boxplayer:stable`, `changelog:com.xbyboxplayer.app:-`, `github:gaozhangmin/boxplayer:beta`, `github:gaozhangmin/boxplayer:stable:original`, `github:gaozhangmin/boxplayer:beta:original` and `changelog:com.alixby.app:-`. The [6.0.4 arm64 update](https://github.com/gaozhangmin/boxplayer/releases/download/v6.0.4/boxplayer-6.0.4-mac-arm64.dmg) is 118,786,563 bytes. Its GitHub SHA-256 is `8a07e758165885f1f6a115347fafca3101db15a4863f45735f660fc03785381c`. The universal DMG above is a separate signed build.

## 历史与实测

On 2026-12-14, compared [6.0.3](https://github.com/gaozhangmin/boxplayer/releases/tag/v6.0.3) (build 6.0.3) and [6.0.4](https://github.com/gaozhangmin/boxplayer/releases/tag/v6.0.4) (build 6.0.4) on Apple Silicon. The installer uses GitHub. The installer refused the 5.0.44 migration without changing its version or inode.

## Reproduction

In an isolated Apple Silicon macOS VM, run `channel-verify` on each official image. Copy the older release, check it with `duo check com.xbyboxplayer.app`, then run `duo install com.xbyboxplayer.app --yes` with the app closed and again from a fresh running copy. Check both version fields, the signature, the backup and the post-install status.
