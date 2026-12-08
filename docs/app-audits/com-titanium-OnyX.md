# OnyX

## 覆盖范围

官网 App 使用 `com.titanium.OnyX`，Developer ID Team 为 `T49MRBL8UL`。
官网按 macOS 大版本分发，Homebrew 管理副本继续由 Homebrew 应答。

| 厂商对应系统 | 实包 | 官网正式版检测与一键 | 结构化日志 |
|---|---|---|---|
| macOS 15 | 4.8.5（250915），通用 | 当前 Mac 的系统大版本为 15 | 厂商当前版本日志只列 macOS 27 系列 |
| macOS 26 | 5.0.6（260925），通用 | 当前 Mac 的系统大版本为 26 | 厂商当前版本日志只列 macOS 27 系列 |
| macOS 27 | 5.1.3（261203），ARM64 | 当前 Mac 的系统大版本为 27 | 5.1 系列逐版日志，跳过在写版本 |

厂商以前从独立路径分发 macOS 27 Beta，例如 `5.1.2 beta`（261031）。
官网当前列正式包，Beta 独立分发路径未接入。

## 检测与安装

官网版本标题与对应 DMG 需在同一节。按当前宿主系统选择，所以在 macOS 升级后可换成
新版系统的 OnyX。官网 DMG 链接在小版本更新时保持不变，Duo 校验原厂签名、bundle ID
和签名 App 内的短版本。

日志页由厂商滚动更新。Duo 只为 5.1 系列读该页的 5.1 正式条目，
避免网页滚动到其他系列后把整页作为旧版本的更新日志显示。

[官网系统与下载列表](https://titanium-software.fr/en/onyx.html) ·
[macOS 27 版本日志](https://titanium-software.fr/en/onyx_release.html)

## 夜扫覆盖

`duo verify` 枚举 `vendor:com.titanium.OnyX:stable:macos-15`、对应的 `macos-26`
和 `macos-27`，以及 macOS 27 的结构化日志。`verify-install` 枚举三个官网 DMG。

## 历史与实测

2026-12-08，Apple Silicon macOS 27.2 VM 检查了三个官网下载包。原始 DMG 挂载时显示
许可，外层镜像未通过 Gatekeeper 的打开评估。三个包内 App 均通过严格签名和公证检查，
签名 Team 与 bundle ID 一致。
