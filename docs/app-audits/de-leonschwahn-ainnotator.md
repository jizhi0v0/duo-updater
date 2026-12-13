# AInnotator

## 更新检测

[官方发布页](https://github.com/porco-rs/ainnotator/releases) 的直装版使用 `de.leonschwahn.ainnotator`。发布资产使用固定名 AInnotator.dmg，按正式 tag 判断版本，下载链接对应同一发布。
仅匹配正式版，保留 Homebrew 托管副本和 App Store 收据的既有分流。

## 历史与实测

抽查版本最早为 0.1.0（1）。上一版 0.1.0（1） 与当前版 0.2.0（2） 的 ID 和 Team `DLYUZB2S4C` 一致。当前主程序架构为 `arm64`，最低系统 26.0。两版均未声明 SUFeedURL。

接入前，0.1.0 的检测结果为 unknown。在 Apple Silicon macOS 27.2 VM 上，channel-verify 命中 GitHub，签名 Release CLI 将关闭的 0.1.0 原位更新到 0.2.0。目录 inode 改变，磁盘版本及构建号符合预期，Team 保持不变。两端均通过严格验签与 Gatekeeper，复检为最新。

在 0.1.0 运行时重复升级，执行 `duo restart` 后旧进程退出，新进程持续运行 10 秒后，复查磁盘版本和构建号，未见回退。

## 一键安装

[本次整包](https://github.com/porco-rs/ainnotator/releases/download/v0.2.0/AInnotator.dmg) 由 GitHub 发布，沿用签名与公证检查。未验证复用应用已下载的包。

## Changelog

用 channel-verify 核对更新日志面板。GitHub 当前发布说明共显示 1 个版本，0.2.0 有 4 条。分节标题包括「New: when the agent runs on another machine」。

## 夜扫覆盖

正式版检测 `github:porco-rs/ainnotator:stable`，整包 `install:github:porco-rs/ainnotator:stable`。本次 `duo verify` 通过，`duo verify-install --full` 整包检查通过，属于首次观测。
