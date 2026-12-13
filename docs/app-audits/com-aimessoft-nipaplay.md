# NipaPlay

## Installed copies

Bundle ID `com.aimessoft.nipaplay`. The current [universal disk image](https://github.com/AimesSoft/NipaPlay-Reload/releases/download/v1.11.13/NipaPlay_1.11.13_macOS_Universal.dmg) requires macOS 12.0. Developer ID Team `H6Y9B5HQ74` signed both images.

The [original 0.0.1 disk image](https://github.com/AimesSoft/NipaPlay-Reload/releases/tag/0.0.1-4) is universal, uses `com.example.nipaplay` and has an ad hoc signature. It has no Sparkle feed. Duo points this copy to the current Classic release and its notes. A bundle ID migration cannot establish a signing Team in common, so there is no automatic replacement.

The signed 1.4.42, 1.11.12 and 1.11.13 universal images share a bundle ID and Team ID. The [updater](https://github.com/AimesSoft/NipaPlay-Reload/blob/v1.11.13/lib/services/update_service.dart) checks the latest stable GitHub release. Its preference controls background checks. The [About page](https://github.com/AimesSoft/NipaPlay-Reload/blob/v1.11.12/lib/settings/pages/about_settings_content.dart#L544-L550) opens a link, so Duo also hands a deferred update to the release page. The [Mac App Store product](https://apps.apple.com/cn/app/nipaplay/id6751284970?platform=mac) also uses this bundle ID. Receipt-bearing installations keep their Store route for product 6751284970. A rescan discards the cached offer if Store ownership changes, even at the same version and path. The direct package and cask routes require the Store receipt to be absent. Duo checks again after the download. The Store route checks the receipt before dispatching an update.

The [publisher’s Homebrew tap](https://github.com/AimesSoft/homebrew-nipaplay-reload/blob/main/Casks/nipaplay-reload.rb) uses the Classic Universal DMG. For a Classic installation owned by that cask, preserve the qualified Homebrew route `aimessoft/nipaplay-reload/nipaplay-reload`. If Next replaces Classic at the same path, the Classic-only tap declines the Next copy, so the Alpha source can answer even with the old receipt. Only the app row can submit this qualified cask. There is no separate package action in Upgrade All, which would bypass the ownership check after download. If a custom Homebrew app folder is outside the scan locations, add the folder to the scan before upgrading this cask. Without a scanned target Duo withholds that package action. A same-named cask from another tap cannot use that offer.

The [Next Alpha releases](https://github.com/AimesSoft/NipaPlay-Reload/releases/tag/v2.0.0-alpha.8) use the same ID and Team. Version 2.0.0-alpha.8 encodes both bundle versions as 2.0.0.8. Although the [built-in checker](https://github.com/AimesSoft/NipaPlay-Reload/blob/v2.0.0-alpha.8/lib/services/update_service.dart) reads the Classic stable endpoint, the publisher actively maintains a separate Next release train. For four-component 2.x versions look up only 2.x Alpha tags and their release notes, compare the numeric bundle versions and pin the universal image to the exact tag. The newest eight Alpha releases were separated by at most one Classic release. A three-component stable installation never sees an Alpha update. Recheck the installed version format against the selected track just before the swap. The changelog uses the original Alpha tag, filters out mismatched universal images and ranks entries by version. Select Universal DMG assets only and exclude PKG, ZIP, Intel and separate Apple Silicon images.

## Detection and installation

Read the [GitHub release](https://api.github.com/repos/AimesSoft/NipaPlay-Reload/releases/latest) and compare marketing versions. Rank eligible releases by version on list fallback. The installer checks the bundle ID, version and signing Team. Both direct images passed strict signature and Gatekeeper checks. The release page, image name and signed bundle must agree on the version. The changelog ranks only tags with a matching Mac image.

| Check | Client or publisher | Duo |
| --- | --- | --- |
| Delta updates | The client links to a full package or checks the publisher’s update service. No applicable Mac delta was observed. | Download the full DMG. |
| Staged packages | No completed package with reusable proof was found. | Download and verify a fresh copy. |

## Changelog

Parse the [published release notes](https://github.com/AimesSoft/NipaPlay-Reload/releases/tag/v1.11.13) as structured Markdown, filtering tags for the installed product and track.

`changelog pane  recipe changelog:com.aimessoft.nipaplay:stable: 23 entries; newest 1.11.13: 24 items, headings ["新功能与体验改进", "Bug 修复"]; first items ["**外挂字幕与内嵌字幕可同时显示** ([#1147](https://gith", "**弹弹play 协议来源支持加载外挂字幕** ([#998](https://", "**改善自定义 Bangumi 镜像下的封面加载** ([#1095](http"]`

Next uses its published tag in the notes.

`changelog pane  recipe changelog:com.aimessoft.nipaplay:alpha: 8 entries; newest 2.0.0-alpha.8: 55 items, headings ["播放", "媒体库", "梨花与对话", "Classic 与其他", "独立的 Next 界面与播放器", "梨花对话与个人工作环境", "媒体身份、资料与整理", "可以按你的习惯整理的书架与图片", "弹幕、字幕、下载与后台任务", "Mesh：让不同设备参与同一项工作", "面向开发者的能力与诊断", "安装与开始使用"]; first items ["**SMB 播放恢复**：Alpha 7 中 SMB 上的视频全部无法播放（本地", "**Windows 上 MDK 硬解不再泄漏显存**：此前每次播放结束约有 3 ", "**Erika 画面跟随布局**：Windows 上收起对话面板后，Erika "]`

## Nightly coverage

`github:AimesSoft/NipaPlay-Reload:stable`, `install:github:AimesSoft/NipaPlay-Reload:stable`, `changelog:com.aimessoft.nipaplay:stable`, `github:AimesSoft/NipaPlay-Reload:alpha`, `install:github:AimesSoft/NipaPlay-Reload:alpha`, `changelog:com.aimessoft.nipaplay:alpha`, `github:AimesSoft/NipaPlay-Reload:stable:original` and `changelog:com.example.nipaplay:stable`. Current DMG size is 202,271,067 bytes. The GitHub SHA-256 is `fb32ad15719b16a383ef794431b15d4296f3afef9a11c4241a9fc7a5937a833e`.

## 历史与实测

On 2026-12-14, compared [1.11.12](https://github.com/AimesSoft/NipaPlay-Reload/releases/tag/v1.11.12) (build 1.11.12) and [1.11.13](https://github.com/AimesSoft/NipaPlay-Reload/releases/tag/v1.11.13) (build 1.11.13) on Apple Silicon. The installer uses GitHub.

## Reproduction

In an isolated Apple Silicon macOS VM, run `channel-verify` on each official image. Copy the older release, check it with `duo check com.aimessoft.nipaplay`, then run `duo install com.aimessoft.nipaplay --yes` with the app closed and again from a fresh running copy. Check both version fields, the signature, the backup and the post-install status.
