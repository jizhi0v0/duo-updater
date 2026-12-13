# Rilmazafone

## 更新检测

[官方发布页](https://github.com/kageroumado/rilmazafone/releases) 的直装版使用 `glass.kagerou.rilmazafone`。GitHub 版包含 CLI 和发布功能，[商店版](https://github.com/kageroumado/rilmazafone/blob/HEAD/REFERENCE.md#build-variants) 功能不同。商店收据副本由 App Store 处理。首版使用 1.0，之后出现 v2.9 和 v2.11.0，接受两段和三段版本，不选择调试符号。
仅匹配正式版，保留 Homebrew 托管副本和 App Store 收据的既有分流。

## 历史与实测

抽查版本最早为 1.0（1）。上一版 2.10.0（17） 与当前版 2.11.0（18） 的 ID 和 Team `52K336H235` 一致。当前主程序架构为 `arm64`，最低系统 26.0。两版均未声明 SUFeedURL。

接入前，2.10.0 的检测结果为 unknown。在 Apple Silicon macOS 27.2 VM 上，channel-verify 命中 GitHub，签名 Release CLI 将关闭的 2.10.0 原位更新到 2.11.0。目录 inode 改变，磁盘版本及构建号符合预期，Team 保持不变。两端均通过严格验签与 Gatekeeper，复检为最新。

在 2.10.0 运行时重复升级，执行 `duo restart` 后旧进程退出，新进程持续运行 10 秒后，复查磁盘版本和构建号，未见回退。

## 一键安装

[本次整包](https://github.com/kageroumado/rilmazafone/releases/download/v2.11.0/Rilmazafone-2.11.0.dmg) 由 GitHub 发布，沿用签名与公证检查。未验证复用应用已下载的包。

## Changelog

用 channel-verify 核对更新日志面板。GitHub 当前发布说明共显示 1 个版本，2.11.0 有 2 条。本版没有单独显示的分节标题。

## 夜扫覆盖

正式版检测 `github:kageroumado/rilmazafone:stable`，整包 `install:github:kageroumado/rilmazafone:stable`。本次 `duo verify` 通过，`duo verify-install --full` 整包检查通过，属于首次观测。
