# Coincide

## 更新检测

[官方发布页](https://github.com/apoorvdarshan/coincide/releases) 的直装版使用 `com.apoorvdarshan.coincide`。同一发布同时提供固定名和带版本号的 DMG。仅选择带版本号的文件。[应用自更新](https://github.com/apoorvdarshan/coincide/blob/v0.1.5/App/Updater.swift)默认开启，可能在窗口关闭时自行重启，另提供 Homebrew tap。
仅匹配正式版，保留 Homebrew 托管副本和 App Store 收据的既有分流。

## 历史与实测

抽查版本最早为 0.1.0（1）。上一版 0.1.5（6） 与当前版 0.1.6（7） 的 ID 和 Team `23RV7FYH36` 一致。当前主程序架构为 `x86_64 arm64`，最低系统 26.0。两版均未声明 SUFeedURL。

接入前，0.1.5 的检测结果为 unknown。在 Apple Silicon macOS 27.2 VM 上，channel-verify 命中 GitHub，签名 Release CLI 将关闭的 0.1.5 原位更新到 0.1.6。目录 inode 改变，磁盘版本及构建号符合预期，Team 保持不变。两端均通过严格验签与 Gatekeeper，复检为最新。

在 0.1.5 运行时重复升级，执行 `duo restart` 后旧进程退出，新进程持续运行 10 秒后，复查磁盘版本和构建号，未见回退。本轮临时关闭应用自身的自动更新，测试后还原原有偏好。

## 一键安装

[本次整包](https://github.com/apoorvdarshan/coincide/releases/download/v0.1.6/Coincide-0.1.6.dmg) 由 GitHub 发布，沿用签名与公证检查。未验证复用应用已下载的包。

## Changelog

用 channel-verify 核对更新日志面板。GitHub 当前发布说明共显示 1 个版本，0.1.6 有 4 条。本版没有单独显示的分节标题。

## 夜扫覆盖

正式版检测 `github:apoorvdarshan/coincide:stable`，整包 `install:github:apoorvdarshan/coincide:stable`。本次 `duo verify` 通过，`duo verify-install --full` 整包检查通过，属于首次观测。
