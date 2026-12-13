# fob

## 更新检测

[官方发布页](https://github.com/olivierzol/fob/releases) 的直装版使用 `dev.fob.app`。[上游](https://github.com/olivierzol/fob) 同时提供 tap 和自行构建说明。自行构建的 ad-hoc 版本没有相同开发者身份，不能自动换成正式签名版。0.9.0 发布记录没有附件，不从中推导安装地址。
仅匹配正式版，保留 Homebrew 托管副本和 App Store 收据的既有分流。

## 历史与实测

抽查版本最早为 0.3.0（4）。上一版 0.17.4（30） 与当前版 0.17.5（31） 的 ID 和 Team `MXL873J84V` 一致。当前主程序架构为 `arm64`，最低系统 13.0。两版均未声明 SUFeedURL。

接入前，0.17.4 的检测结果为 unknown。在 Apple Silicon macOS 27.2 VM 上，channel-verify 命中 GitHub，签名 Release CLI 将关闭的 0.17.4 原位更新到 0.17.5。目录 inode 改变，磁盘版本及构建号符合预期，Team 保持不变。两端均通过严格验签与 Gatekeeper，复检为最新。

在 0.17.4 运行时重复升级，执行 `duo restart` 后旧进程退出，新进程持续运行 10 秒后，复查磁盘版本和构建号，未见回退。

## 一键安装

[本次整包](https://github.com/olivierzol/fob/releases/download/v0.17.5/fob-0.17.5.zip) 由 GitHub 发布，沿用签名与公证检查。未验证复用应用已下载的包。

## Changelog

用 channel-verify 核对更新日志面板。GitHub 当前发布说明共显示 1 个版本，0.17.5 有 2 条。上游的「Clearer policy-store message (#46)」在本版未作为独立分节显示。

## 夜扫覆盖

正式版检测 `github:olivierzol/fob:stable`，整包 `install:github:olivierzol/fob:stable`。本次 `duo verify` 通过，`duo verify-install --full` 整包检查通过，属于首次观测。
