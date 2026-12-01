# OpenMouse Desktop

## 基本信息

- Bundle ID 为 `app.openmouse.desktop`，厂商通过 [OpenMouse-Project/Desktop](https://github.com/OpenMouse-Project/Desktop/releases) 发布。
- 已核对从首个公开 macOS 版本到 1.0.3 的四个正式版 DMG，内含 arm64 `OpenMouse.app`，Bundle ID 和签名标识相同。包内短版本与构建版本均为 tag 去掉前缀 `v`。
- Arch Linux 开发版使用 `-arch-dev.N` 后缀并标记为 GitHub prerelease，只发布 Linux tarball 和摘要。Windows 安装器与 macOS DMG 一起发布。
- 应用内置更新器读取同一仓库的 `releases/latest/download/latest.json`，按平台选择文件并校验下载摘要。macOS 包未声明 Sparkle feed 或 Electron 更新清单。

## 覆盖矩阵

| macOS 发布轨 | 更新检测 | 一键更新 | 更新日志 |
|---|---|---|---|
| GitHub Stable | GitHub `/releases/latest`，只接受 `vX.Y.Z` | 用户开启按文件哈希一键更新后使用 `OpenMouse.dmg` | GitHub 正式版正文按版本结构化 |

## 一键安装

官方 DMG 的应用使用 ad-hoc 签名，封印可通过严格校验。GitHub 为 DMG 发布 SHA-256 摘要。现有 `.publishedDigestOnly` 路径校验摘要、签名类型、应用标识和版本后原位替换。该路径下载全量 DMG。

## 夜扫覆盖

GitHub 规则自动进入版本检测和安装包检查，ID 分别为 `github:OpenMouse-Project/Desktop:stable` 和 `install:github:OpenMouse-Project/Desktop:stable`。结构化日志由 changelog 注册表枚举，ID 为 `changelog:app.openmouse.desktop:-`。

`duo verify --only app.openmouse.desktop --samples` 实测版本和日志两项均通过，解析出四个正式版。`duo verify-install --only app.openmouse.desktop --full` 下载官方 DMG 并通过包体检查，识别到 arm64 和预期的 Bundle ID。
