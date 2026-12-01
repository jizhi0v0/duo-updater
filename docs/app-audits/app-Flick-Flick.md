# Flick

## 发行与覆盖

Flick 通过 [GitHub Releases](https://github.com/MohtashamMurshid/flick/releases) 发布。已核对全部三个公开 macOS 版本（0.1.0、0.1.1、0.1.2）的官方 DMG。它们都包含 arm64 `Flick.app`，Bundle ID 和签名标识均为 `app.Flick.Flick`，短版本和构建版本均等于 tag 去掉前缀 `v`，最低系统版本均为 macOS 26.0。

| macOS 发布轨 | 更新检测 | 一键更新 | 更新日志 |
|---|---|---|---|
| GitHub Stable | GitHub `/releases/latest`，匹配 `vX.Y.Z` | 用户允许按发布摘要更新后，使用官方 `Flick-macOS-arm64.dmg` | 按版本解析 GitHub 正式版正文 |

目前公开 tag 均为正式版。官网安装脚本下载同一个 DMG。应用从 0.1.1 开始查询 GitHub 的最新正式版并提示用户下载安装。包内没有 Sparkle 或 Electron 更新配置。[安装脚本](https://github.com/MohtashamMurshid/flick/blob/v0.1.2/scripts/install-macos.sh) · [0.1.1 发布说明](https://github.com/MohtashamMurshid/flick/releases/tag/v0.1.1) · [更新代码](https://github.com/MohtashamMurshid/flick/blob/v0.1.2/apps/desktop/src/updates.rs)

Homebrew 的同名 `flick` cask 来自 getflick.dev，使用另一套发行与版本。[Homebrew cask](https://formulae.brew.sh/cask/flick)

## 一键更新

三个 DMG 内的应用均为 ad-hoc 签名，无 Team ID，均通过严格封印检查。GitHub 为每个 DMG 提供 SHA-256 摘要。现有 `.publishedDigestOnly` 路径要求用户启用相应设置，校验文件摘要、签名、应用标识和版本，再原位替换。安装器从解包后的 Info.plist 读取系统要求。Duo 选择完整的 arm64 DMG，Intel、Windows 和 Linux 附件不进入 macOS 更新路径。

Apple Silicon macOS 27.2 VM 使用 Developer ID 签名的 Duo Release CLI 实测。关闭设置时，Duo 跳过更新并保留 0.1.1。开启后，Flick 在退出和运行时都能从 0.1.1 升到 0.1.2。新版通过严格签名校验，重新检查显示已是最新。`duo restart` 启动了 0.1.2 的新进程。官方包使用 ad-hoc 签名，Gatekeeper 的独立评估显示 `rejected`。

## 夜扫覆盖

GitHub 检测、安装包检查和结构化日志分别由 `github:MohtashamMurshid/flick:stable`、`install:github:MohtashamMurshid/flick:stable` 和 `changelog:app.Flick.Flick:-` 枚举。

同一 VM 中，`duo verify --only app.Flick.Flick --samples` 的 GitHub 规则与 changelog 均通过，解析出 0.1.2、0.1.1、0.1.0 三个版本。`duo verify-install --only app.Flick.Flick --full` 首次观察通过，检查的是 41,824,734 字节的官方 0.1.2 DMG，读取到预期的 Bundle ID、arm64 和 macOS 26.0 最低要求。
