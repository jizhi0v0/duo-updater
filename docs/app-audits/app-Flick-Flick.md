# Flick

## 发行与覆盖

Flick 通过 [GitHub Releases](https://github.com/MohtashamMurshid/flick/releases) 发布。已核对全部三个公开 macOS 版本（0.1.0、0.1.1、0.1.2）的官方 DMG。它们都包含 arm64 `Flick.app`，Bundle ID 和签名标识均为 `app.Flick.Flick`，短版本和构建版本均等于 tag 去掉前缀 `v`，最低系统版本均为 macOS 26.0。

| macOS 发布轨 | 更新检测 | 一键更新 | 更新日志 |
|---|---|---|---|
| GitHub Stable | GitHub `/releases/latest`，匹配 `vX.Y.Z` | 用户允许按发布摘要更新后，使用官方 `Flick-macOS-arm64.dmg` | 按版本解析 GitHub 正式版正文 |

目前公开 tag 均为正式版。官网安装脚本也下载同一个 DMG。[0.1.1 的发布说明](https://github.com/MohtashamMurshid/flick/releases/tag/v0.1.1)引入应用内更新提醒。[更新代码](https://github.com/MohtashamMurshid/flick/blob/v0.1.2/apps/desktop/src/updates.rs)读取 GitHub 的最新正式版并提供下载链接。换包由用户执行，包内没有 Sparkle 或 Electron 更新配置。

## 一键更新

三个 DMG 内的应用均为 ad-hoc 签名，无 Team ID，均通过严格封印检查。GitHub 为每个 DMG 提供 SHA-256 摘要。现有 `.publishedDigestOnly` 路径要求用户启用相应设置，校验文件摘要、签名、应用标识和版本，再原位替换。安装器从解包后的 Info.plist 读取系统要求。Duo 选择完整的 arm64 DMG，Intel、Windows 和 Linux 附件不进入 macOS 更新路径。

## 夜扫覆盖

GitHub 检测、安装包检查和结构化日志分别由 `github:MohtashamMurshid/flick:stable`、`install:github:MohtashamMurshid/flick:stable` 和 `changelog:app.Flick.Flick:-` 枚举。
