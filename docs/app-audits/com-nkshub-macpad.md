# MacPad

## 更新检测

[官方发布页](https://github.com/nks-hub/nks-macpad/releases) 的直装版使用 `com.nkshub.macpad`。仅匹配带 arm64 和 12 位十六进制后缀的 ZIP，排除校验文件。三个版本的构建号均为 1，比较营销版本。上游从 0.2.1 支持自更新，0.2.2 加入可选的退出时安装。关闭状态的实测从没有待安装包的副本开始。
仅匹配正式版，保留 Homebrew 托管副本和 App Store 收据的既有分流。

## 历史与实测

抽查版本最早为 0.2.0（1）。上一版 0.2.1（1） 与当前版 0.2.2（1） 的 ID 和 Team `DG3SLRLF7A` 一致。当前主程序架构为 `arm64`，最低系统 14.0。两版均未声明 SUFeedURL。

接入前，0.2.1 的检测结果为 unknown。在 Apple Silicon macOS 27.2 VM 上，channel-verify 命中 GitHub，签名 Release CLI 将关闭的 0.2.1 原位更新到 0.2.2。目录 inode 改变，磁盘版本及构建号符合预期，Team 保持不变。两端均通过严格验签与 Gatekeeper，复检为最新。

在 0.2.1 运行时重复升级，执行 `duo restart` 后旧进程退出，新进程持续运行 10 秒后，复查磁盘版本和构建号，未见回退。

## 一键安装

[本次整包](https://github.com/nks-hub/nks-macpad/releases/download/v0.2.2/MacPad-0.2.2-arm64-f5e3ad69aa15.zip) 由 GitHub 发布，沿用签名与公证检查。未验证复用应用已下载的包。

## Changelog

用 channel-verify 核对更新日志面板。GitHub 当前发布说明共显示 1 个版本，0.2.2 有 12 条。分节标题包括「Added」「Fixed」。

## 夜扫覆盖

正式版检测 `github:nks-hub/nks-macpad:stable`，整包 `install:github:nks-hub/nks-macpad:stable`。本次 `duo verify` 通过，`duo verify-install --full` 整包检查通过，属于首次观测。
