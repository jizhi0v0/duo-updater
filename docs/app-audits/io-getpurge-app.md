# Purge

## 更新检测

[官方发行页](https://github.com/jithin-sabu/purge-app/releases) 的直装版使用 `io.getpurge.app`。两个版本声明相同的 [Sparkle 源](https://updates.purgemac.com/appcast.xml) 和 EdDSA 公钥。沿用包内更新路径。
Homebrew 托管副本沿用既有来源优先级。

## 历史与实测

2026-12-12 在 Apple Silicon macOS 27.2 VM 核对 1.20.0（51）和 1.21.1（52）两个 DMG。Team 为 `BX83ZBV95B`，严格验签通过。当前包的最低系统为 13.0。
在 VM 对两个 DMG 运行 channel-verify，Sparkle 对 1.20.0 提供 1.21.1，新版显示已是最新。当前主程序为 universal，两版均通过 Gatekeeper。

旧包 1.0（`io.getpurge.app`）未声明更新源或 EdDSA 公钥。签名 Team 与当前包一致。只对缺失更新源的直装副本补充地址。旧包监控为 `install:sparkle:io.getpurge.app:stable:legacy-no-key`。

1.0 的签名属于 Apple Development，未通过 Gatekeeper。只核验了早期版本检测，未启动该包。

## Changelog

Sparkle 内联发布说明。实测 40 个版本，1.21.1 含 7 条。本版无独立分节标题。

## 一键安装

旧版命中[完整安装包](https://updates.purgemac.com/download/v1.21.1/Purgev1.21.1.dmg)，本次检测未返回差分。包内有 watch 和 helper 的 LaunchAgent、LaunchDaemon 声明。未验证已注册的服务。

## 夜扫覆盖

整包夜扫解析清单版本并验证归档，结果为 `install:sparkle:io.getpurge.app:stable`。

缺失声明时使用的清单地址由 `feed:io.getpurge.app` 单独检查。
