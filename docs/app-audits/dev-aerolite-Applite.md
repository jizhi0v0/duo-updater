# Applite

## 更新检测

[官方发行页](https://github.com/milanvarady/Applite/releases) 的直装版使用 `dev.aerolite.Applite`。两个版本声明相同的 [Sparkle 源](https://milanvarady.github.io/Applite/appcast.xml) 和 EdDSA 公钥。沿用包内更新路径。
Homebrew 托管副本沿用既有来源优先级。

## 历史与实测

2026-12-12 在 Apple Silicon macOS 27.2 VM 核对 1.4.0（19）和 1.4.2（21）两个 DMG。Team 为 `9CLTNBW4Z3`，严格验签通过。当前包的最低系统为 14.0。
在 VM 对两个 DMG 运行 channel-verify，Sparkle 对 1.4.0 提供 1.4.2，新版显示已是最新。当前主程序为 universal，两版均通过 Gatekeeper。

## Changelog

GitHub 正式发布说明。实测 9 个版本，1.4.2 含 5 条。保留「Fixes」、「New Features」、「Known Issues」分节。

## 一键安装

旧版命中[完整安装包](https://github.com/milanvarady/Applite/releases/download/v1.4.2/Applite.dmg)，本次检测未返回差分。

## 夜扫覆盖

版本和整包检查分别使用 `sparkle:dev.aerolite.Applite:stable` 和 `install:sparkle:dev.aerolite.Applite:stable`。另由 `changelog:dev.aerolite.Applite:stable` 检查日志。
