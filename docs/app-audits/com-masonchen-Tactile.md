# Tactile

## 更新检测

[官方发行页](https://github.com/Mason363/Tactile/releases) 的直装版使用 `com.masonchen.Tactile`。两个版本声明相同的 [Sparkle 源](https://raw.githubusercontent.com/Mason363/Tactile/main/appcast.xml) 和 EdDSA 公钥。沿用包内更新路径。
Homebrew 托管副本沿用既有来源优先级。

## 实包验证

2026-12-12 在 Apple Silicon macOS 27.2 VM 核对 1.1.5（10）和 1.2.0（11）两个 DMG。Team 为 `8GFSXN32MA`，严格验签通过。当前包的最低系统为 14.6。
在 VM 对两个 DMG 运行 channel-verify，Sparkle 对 1.1.5 提供 1.2.0，新版显示已是最新。当前主程序为 universal，两版均通过 Gatekeeper。

## Changelog

Sparkle 内联发布说明。实测 4 个版本，1.2.0 含 4 条。本版无独立分节标题。

## 一键安装

旧版命中[完整安装包](https://github.com/Mason363/Tactile/releases/download/v1.2.0/Tactile-1.2.0.zip)，本次检测未返回差分。

## 夜扫覆盖

整包夜扫解析清单版本并验证归档，结果为 `install:sparkle:com.masonchen.Tactile:stable`。

1.0 是 Apple Development 签名，未通过 Gatekeeper，未启动。没有 EdDSA 公钥。对应的整包检查为 `install:sparkle:com.masonchen.Tactile:stable:legacy-no-key`。
