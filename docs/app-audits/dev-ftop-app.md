# Ftop

## 更新检测

[官方发行页](https://github.com/Nongfsq/ftop/releases) 的直装版使用 `dev.ftop.app`。GitHub 正式版使用 arm64 ZIP，与上游更新器选择一致。
Homebrew 托管副本沿用既有来源优先级。

## 历史与实测

2026-12-12 在 Apple Silicon macOS 27.2 VM 核对 0.2.10（13）和 0.2.11（14）两个 DMG。Team 为 `YHQ2HJF58N`，严格验签通过。当前包的最低系统为 15.0。
在 VM 对两个 DMG 运行 channel-verify，GitHub 对 0.2.10 提供 0.2.11，新版显示已是最新。当前主程序为 arm64，两版均通过 Gatekeeper。

## Changelog

GitHub 正式发布说明。实测 1 个版本，0.2.11 含 1 条。本版无独立分节标题。

## 一键安装

旧版命中[完整安装包](https://github.com/Nongfsq/ftop/releases/download/v0.2.11/Ftop-0.2.11-arm64.zip)，本次检测未返回差分。旧版 0.1.0 和 0.1.1 的官方 ZIP 也使用同一 ID，VM 检出新版，但没有 Team ID。旧副本需要手动迁移至签名版。新版已有 Developer ID，不能用仅适用于无签名发行的摘要路径绕开身份检查。

[上游更新器](https://github.com/Nongfsq/ftop/blob/v0.2.11/Sources/FtopApp/Updater.swift) 使用临时 ZIP 替换主应用，不更改另装的特权辅助工具。Duo 同样不安装该工具。

## 夜扫覆盖

版本和整包检查分别使用 `github:Nongfsq/ftop:stable` 和 `install:github:Nongfsq/ftop:stable`。
