# Winc

## 发布渠道与实包核验

2026-12-25 检查[官网下载页](https://winc.si/downloads/)、[GitHub Releases](https://github.com/DEEIX-AI/Winc/releases) 和 [Homebrew winc](https://formulae.brew.sh/cask/winc)。Cask 指向同一稳定版 GitHub DMG，另建命令行链接，未实测由 Homebrew 管理的升级。未发现独立商店版或其他 Bundle ID。

| 实包 | `com.deeix.winc` 的 SUFeedURL（相对 https://winc.si/releases/） | 签名 |
| --- | --- | --- |
| Stable 0.1.451、0.3.978、0.3.1030 | appcast-macos-arm64.xml | Y45GJWGCV5 |
| Nightly 0.3.1031-nightly.2、.3 | nightly/appcast-macos-arm64.xml | ad hoc |
| 两轨最新 x64 | 同轨 appcast-macos-x86_64.xml | 与对应 arm64 相同 |

两个版本字段均保留完整版本号。扫描读取包内源区分渠道，版本检测沿用 Sparkle。两个渠道各有自己的 Ed25519 公钥，要求签名源和解包前验签。夜扫分别监控两个 arm64 源。当前源各有一个未标 channel 的整包，最低 macOS 11，未见差分或已暂存包。保留包内架构选择和动态系统要求，不从 GitHub 列表挑安装包。

稳定版日志取 GitHub 数字三段标签。抽查的 Nightly 发布说明以下载清单为主，排除稳定版日志回退。

## 如何复验

从对应 GitHub 标签取 arm64 DMG，挂载后复制 winc.app 到隔离目录。检查 Info.plist 的 SUFeedURL、SUPublicEDKey 及签名，再扫描、安装、重扫。实测 0.3.978 → 0.3.1030 和 0.3.1031-nightly.2 → 0.3.1031-nightly.3 均通过 Sparkle 安装并复查为最新。x64 仅核对包，未运行。
