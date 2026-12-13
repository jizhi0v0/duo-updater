# Screenshots

## 更新检测

[官方发布页](https://github.com/ciro-maciel/screenshots/releases) 的直装版使用 `click.ciromaciel.screenshots`。文件名包含版本和小写 macos 后缀，只选这一路径的 DMG。
仅匹配正式版，保留 Homebrew 托管副本和 App Store 收据的既有分流。

## 历史与实测

抽查版本最早为 0.2.0（0.2.0）。上一版 0.3.5（0.3.5） 与当前版 0.3.6（0.3.6） 的 ID 和 Team `4X58N3TK8V` 一致。当前主程序架构为 `arm64`，最低系统 14.0。两版均未声明 SUFeedURL。

接入前，0.3.5 的检测结果为 unknown。在 Apple Silicon macOS 27.2 VM 上，channel-verify 命中 GitHub，签名 Release CLI 将关闭的 0.3.5 原位更新到 0.3.6。目录 inode 改变，磁盘版本及构建号符合预期，Team 保持不变。两端均通过严格验签与 Gatekeeper，复检为最新。

在 0.3.5 运行时重复升级，执行 `duo restart` 后旧进程退出，新进程持续运行 10 秒后，复查磁盘版本和构建号，未见回退。

## 一键安装

[本次整包](https://github.com/ciro-maciel/screenshots/releases/download/v0.3.6/Screenshots-0.3.6-macos.dmg) 由 GitHub 发布，沿用签名与公证检查。未验证复用应用已下载的包。

## Changelog

用 channel-verify 核对更新日志面板。GitHub 当前发布说明共显示 1 个版本，0.3.6 有 4 条。本版没有单独显示的分节标题。

## 夜扫覆盖

正式版检测 `github:ciro-maciel/screenshots:stable`，整包 `install:github:ciro-maciel/screenshots:stable`。本次 `duo verify` 通过，`duo verify-install --full` 整包检查通过，属于首次观测。
