# Cadran

## 更新检测

[官方发行页](https://github.com/Ilyomix/Cadran-releases/releases) 的直装版使用 `ilyomix.Cadran`。两个版本声明相同的 [Sparkle 源](https://github.com/Ilyomix/Cadran-releases/releases/latest/download/appcast.xml) 和 EdDSA 公钥。沿用包内更新路径。
Homebrew 托管副本沿用既有来源优先级。

## 历史与实测

2026-12-12 在 Apple Silicon macOS 27.2 VM 核对 2.0.2（82）和 2.0.3（83）两个 DMG。Team 为 `M9M8ULNAB2`，严格验签通过。当前包的最低系统为 14.0。
在 VM 对两个 DMG 运行 channel-verify，Sparkle 对 2.0.2 提供 2.0.3，新版显示已是最新。当前主程序为 universal，两版均通过 Gatekeeper。

## Changelog

GitHub 正式发布说明。实测 35 个版本，2.0.3 含 2 条。本版无独立分节标题。

## 一键安装

旧版命中[完整安装包](https://github.com/Ilyomix/Cadran-releases/releases/download/v2.0.3/Cadran-2.0.3.zip)，本次检测未返回差分。

## 夜扫覆盖

版本和整包检查分别使用 `sparkle:ilyomix.Cadran:stable` 和 `install:sparkle:ilyomix.Cadran:stable`。另由 `changelog:ilyomix.Cadran:stable` 检查日志。
