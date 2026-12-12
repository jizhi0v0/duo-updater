# OpenDisplay

## 更新检测

[官方发行页](https://github.com/peetzweg/opendisplay/releases) 的直装版使用 `com.peetzweg.opensidecar.mac`。两个版本声明相同的 [Sparkle 源](https://opendisplay.app/appcast.xml) 和 EdDSA 公钥。沿用包内更新路径。
Homebrew 托管副本沿用既有来源优先级。

## 历史与实测

2026-12-12 在 Apple Silicon macOS 27.2 VM 核对 1.32.0（263）和 1.33.0（266）两个 DMG。Team 为 `FCL75KKM67`，严格验签通过。当前包的最低系统为 14.0。
在 VM 对两个 DMG 运行 channel-verify，Sparkle 对 1.32.0 提供 1.33.0，新版显示已是最新。当前主程序为 universal，两版均通过 Gatekeeper。

原始 OpenSidecar 1.0（构建 1）的 ID 为 `sh.peet.opensidecar.mac`，无 SUFeedURL 和 Team ID。VM 中通过同一项目的 GitHub 正式发布记录检测到 1.33.0。仅提示更新，需手动安装。没有同团队签名证据，不能跨 ID 自动换包。夜扫以 `github:peetzweg/opendisplay:stable` 检查。

## Changelog

GitHub 正式发布说明。实测 40 个版本，1.33.0 含 2 条。保留「Features」、「Bug Fixes」分节。

## 一键安装

旧版命中[完整安装包](https://github.com/peetzweg/opendisplay/releases/download/v1.33.0/OpenDisplay.dmg)，本次检测未返回差分。

## 夜扫覆盖

整包夜扫解析清单版本并验证归档，结果为 `install:sparkle:com.peetzweg.opensidecar.mac:stable`。另由 `changelog:com.peetzweg.opensidecar.mac:stable` 检查日志。

OpenSidecar 1.0 没有 EdDSA 公钥。此版缺少 SUFeedURL，与新版本的 ID 和签名团队一致。对没有声明的副本补上正式版地址。对应的整包检查为 `install:sparkle:com.peetzweg.opensidecar.mac:stable:legacy-no-key`。

缺失声明时使用的清单地址由 `feed:com.peetzweg.opensidecar.mac` 单独检查。
