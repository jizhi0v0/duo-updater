# YesPlayMusic

## Installed copies

Bundle ID `com.0xtangerine.yesplaymusic`. The current [arm64 disk image](https://github.com/qier222/YesPlayMusic/releases/download/v3.1.1/YesPlayMusic-3.1.1-macos.dmg) requires macOS 12.0. Developer ID Team `J8L5FR7WZ3` signed both images.

The [Flutter rewrite](https://github.com/qier222/YesPlayMusic#what-is-this) uses a new ID and supports plugins. Earlier Electron 0.2.1 and [0.4.11](https://github.com/qier222/YesPlayMusic/releases/tag/v0.4.11) use `com.electron.yesplaymusic`. The Apple Silicon 0.4.11 image failed strict verification and declares a GitHub Electron provider. The [publisher’s migration notice](https://github.com/qier222/YesPlayMusic/blob/v3.1.1/.github/workflows/release.yml#L350-L362) only supplies a version and points Electron users to Releases. Duo offers the Flutter release page and notes to these installations without a download or an automatic swap.

R3PLAY 2.0.0 uses `app.r3play`. Its signature failed strict verification. The publisher’s Electron migration notice does not identify this separate prerelease product. Neither earlier ID receives the Flutter Sparkle feed.

The [Mac updater](https://github.com/qier222/YesPlayMusic/blob/v3.1.1/lib/updater.dart) selects its Sparkle URL at runtime. Official 3.0.0, 3.1.0 and 3.1.1 Apple Silicon images contain the same EdDSA key and no Info.plist feed URL. Use [the arm64 appcast](https://github.com/qier222/YesPlayMusic/releases/latest/download/appcast-macos.xml) for the missing feed. Intel has a separate appcast. The nightly catalog verifies the enclosure against the observed public key. The appcast metadata is unsigned. The changelog accepts only tags for the Flutter generation.

## Detection and installation

Read the Sparkle appcast and select the signed ZIP enclosure. The installer checks the bundle ID, version and signing Team. Both direct images passed strict signature and Gatekeeper checks. Sparkle also verifies the enclosure using the installed EdDSA key.

| Check | Client or publisher | Duo |
| --- | --- | --- |
| Delta updates | The app’s own updater reads the Sparkle appcast. No applicable Mac delta was observed. | Download the full ZIP. |
| Staged packages | No completed package with reusable proof was found. | Download and verify a fresh copy. |

## Changelog

Parse the [published release notes](https://github.com/qier222/YesPlayMusic/releases/tag/v3.1.1) as structured Markdown, filtering tags for the installed product and track.

`changelog pane  recipe changelog:com.0xtangerine.yesplaymusic:stable: 3 entries; newest 3.1.1: 112 items, headings ["✨ 新功能", "🖥️ 系统集成", "💡 改进", "🐛 修复", "✨ 新功能", "🖥️ 系统集成", "🔌 插件", "💡 改进", "🐛 修复", "⚡ 性能", "📦 下载", "✨ What\'s New", "🖥️ System Integration", "💡 Improvements", "🐛 Bug Fixes", "✨ What\'s New", "🖥️ System Integration", "🔌 Plugins", "💡 Improvements", "🐛 Bug Fixes", "⚡ Performance", "📦 Download"]; first items ["**Dock 封面**（macOS）：播放时 Dock 图标变成当前专辑封面，裁", "**8 种新语言**：应用和官网新增印尼语、意大利语、荷兰语、波兰语、葡萄牙语、", "**Windows ARM64**：Surface Pro X 等 Window"]`

For Electron 0.4.11, the VM reported the 3.1.1 update with a manual route. Both its version and inode stayed unchanged.

`changelog pane  recipe changelog:com.electron.yesplaymusic:stable: 3 entries; newest 3.1.1: 112 items, headings ["✨ 新功能", "🖥️ 系统集成", "💡 改进", "🐛 修复", "✨ 新功能", "🖥️ 系统集成", "🔌 插件", "💡 改进", "🐛 修复", "⚡ 性能", "📦 下载", "✨ What\'s New", "🖥️ System Integration", "💡 Improvements", "🐛 Bug Fixes", "✨ What\'s New", "🖥️ System Integration", "🔌 Plugins", "💡 Improvements", "🐛 Bug Fixes", "⚡ Performance", "📦 Download"]; first items ["**Dock 封面**（macOS）：播放时 Dock 图标变成当前专辑封面，裁", "**8 种新语言**：应用和官网新增印尼语、意大利语、荷兰语、波兰语、葡萄牙语、", "**Windows ARM64**：Surface Pro X 等 Window"]`

## Nightly coverage

`sparkle:com.0xtangerine.yesplaymusic:stable`, `install:sparkle:com.0xtangerine.yesplaymusic:stable`, `changelog:com.0xtangerine.yesplaymusic:stable`, `github:qier222/YesPlayMusic:stable` and `changelog:com.electron.yesplaymusic:stable` for the manual notification. The [3.1.1 update ZIP](https://github.com/qier222/YesPlayMusic/releases/download/v3.1.1/YesPlayMusic-3.1.1-macos.zip) is 21,177,306 bytes. GitHub publishes SHA-256 `a7673a62014e1c5e02c86ccef320311b41168a2657a52f7279fd9d17e553f9a4`. The initial-install DMG above is separate.

## 历史与实测

On 2026-12-14, compared [3.1.0](https://github.com/qier222/YesPlayMusic/releases/tag/v3.1.0) (build 30100) and [3.1.1](https://github.com/qier222/YesPlayMusic/releases/tag/v3.1.1) (build 30101) on Apple Silicon. The installer uses Sparkle.

## Reproduction

In an isolated Apple Silicon macOS VM, run `channel-verify` on each official image. Copy the older release, check it with `duo check com.0xtangerine.yesplaymusic`, then run `duo install com.0xtangerine.yesplaymusic --yes` with the app closed and again from a fresh running copy. Check both version fields, the signature, the backup and the post-install status.
