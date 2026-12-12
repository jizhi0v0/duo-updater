# OhMyShot

## 更新检测

[官方发行页](https://github.com/MMFoundation/OhMyShot/releases) 的直装版使用 `io.github.fzlzjerry.ohmyshot`。两个版本声明相同的 [Sparkle 源](https://www.ohmyshot.org/updates/appcast) 和 EdDSA 公钥。沿用包内更新路径。
Homebrew 托管副本沿用既有来源优先级。

## 实包验证

2026-12-12 在 Apple Silicon macOS 27.2 VM 核对 0.10.0（14）和 0.10.1（15）两个 DMG。Team 为 `DT6YQU64FF`，严格验签通过。当前包的最低系统为 15.0。
在 VM 对两个 DMG 运行 channel-verify，Sparkle 对 0.10.0 提供 0.10.1，新版显示已是最新。当前主程序为 arm64，两版均通过 Gatekeeper。

## Changelog

Sparkle 内联发布说明。实测 6 个版本，0.10.1 含 249 条。保留「Instant Replay fixes」分节。

## 一键安装

旧版命中[完整安装包](https://github.com/MMFoundation/OhMyShot/releases/download/v0.10.1/OhMyShot-0.10.1.zip)，本次检测未返回差分。

## 夜扫覆盖

版本和整包检查分别使用 `sparkle:io.github.fzlzjerry.ohmyshot:stable` 和 `install:sparkle:io.github.fzlzjerry.ohmyshot:stable`。
