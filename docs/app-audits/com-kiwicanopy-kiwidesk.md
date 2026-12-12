# KiwiDesk

## 更新检测

[官方发行页](https://github.com/KiwiCanopy/KiwiDesk/releases) 的直装版使用 `com.kiwicanopy.kiwidesk`。两个版本声明相同的 [Sparkle 源](https://kiwidesk.kiwicanopy.com/appcast.xml) 和 EdDSA 公钥。沿用包内更新路径。
Homebrew 托管副本沿用既有来源优先级。

## 实包验证

2026-12-12 在 Apple Silicon macOS 27.2 VM 核对 6.0.3（6.0.3）和 6.1.0（6.1.0）两个 DMG。Team 为 `83QPXCL4T7`，严格验签通过。当前包的最低系统为 14.0。
在 VM 对两个 DMG 运行 channel-verify，Sparkle 对 6.0.3 提供 6.1.0，新版显示已是最新。当前主程序为 arm64，两版均通过 Gatekeeper。

## Changelog

Sparkle 内联发布说明。实测 37 个版本，6.1.0 含 15 条。保留「New」、「Improved」、「Fixed」、「Lua & CLI」分节。

## 一键安装

旧版命中[完整安装包](https://github.com/KiwiCanopy/KiwiDesk/releases/download/v6.1.0/KiwiDesk-6.1.0.zip)，本次检测未返回差分。

## 夜扫覆盖

版本和整包检查分别使用 `sparkle:com.kiwicanopy.kiwidesk:stable` 和 `install:sparkle:com.kiwicanopy.kiwidesk:stable`。
