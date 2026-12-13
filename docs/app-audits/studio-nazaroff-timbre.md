# Timbre

## 更新检测

[官方发布页](https://github.com/aonetimeusername/timbre/releases) 的直装版使用 `studio.nazaroff.timbre`。发行页同时包含固定名 DMG、带版本的 DMG 和校验清单。只选带版本的磁盘映像。
仅匹配正式版，保留 Homebrew 托管副本和 App Store 收据的既有分流。

## 历史与实测

抽查版本最早为 1.0.0（38）。上一版 1.0.0（38） 与当前版 1.1.0（64） 的 ID 和 Team `PJC7K6A3U5` 一致。当前主程序架构为 `x86_64 arm64`，最低系统 14.2。两版均未声明 SUFeedURL。

接入前，1.0.0 的检测结果为 unknown。在 Apple Silicon macOS 27.2 VM 上，channel-verify 命中 GitHub，签名 Release CLI 将关闭的 1.0.0 原位更新到 1.1.0。目录 inode 改变，磁盘版本及构建号符合预期，Team 保持不变。两端均通过严格验签与 Gatekeeper，复检为最新。

在 1.0.0 运行时重复升级，执行 `duo restart` 后旧进程退出，新进程持续运行 10 秒后，复查磁盘版本和构建号，未见回退。

## 一键安装

[本次整包](https://github.com/aonetimeusername/timbre/releases/download/v1.1.0/Timbre-1.1.0.dmg) 由 GitHub 发布，沿用签名与公证检查。未验证复用应用已下载的包。

## Changelog

用 channel-verify 核对更新日志面板。GitHub 当前发布说明共显示 1 个版本，1.1.0 有 1 条。本版没有单独显示的分节标题。

## 夜扫覆盖

正式版检测 `github:aonetimeusername/timbre:stable`，整包 `install:github:aonetimeusername/timbre:stable`。本次 `duo verify` 通过，`duo verify-install --full` 整包检查通过，属于首次观测。
