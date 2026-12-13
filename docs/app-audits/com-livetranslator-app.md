# Live Translator

## 更新检测

[官方发布页](https://github.com/umutcetinkaya/live-translator/releases) 的直装版使用 `com.livetranslator.app`。应用的[更新模块](https://github.com/umutcetinkaya/live-translator/blob/v0.2.3/src/update_check.py)查询 GitHub 正式版。只匹配带 v 前缀版本和 macOS 后缀的 DMG，首次运行由启动器拉起设置向导。本次在向导阶段升级，`duo restart` 后启动器和向导的 PID 均变化，复核后关闭向导。未安装模型或测试翻译功能。
仅匹配正式版，保留 Homebrew 托管副本和 App Store 收据的既有分流。

## 历史与实测

抽查版本最早为 0.0.1（0.0.1）。上一版 0.2.3（0.2.3） 与当前版 0.2.4（0.2.4） 的 ID 和 Team `BD927P383Y` 一致。当前主程序架构为 `arm64`，最低系统 13.0。两版均未声明 SUFeedURL。

接入前，0.2.3 的检测结果为 unknown。在 Apple Silicon macOS 27.2 VM 上，channel-verify 命中 GitHub，签名 Release CLI 将关闭的 0.2.3 原位更新到 0.2.4。目录 inode 改变，磁盘版本及构建号符合预期，Team 保持不变。两端均通过严格验签与 Gatekeeper，复检为最新。

在 0.2.3 运行时重复升级，执行 `duo restart` 后旧进程退出，新进程持续运行 10 秒后，复查磁盘版本和构建号，未见回退。

## 一键安装

[本次整包](https://github.com/umutcetinkaya/live-translator/releases/download/v0.2.4/LiveTranslator-v0.2.4-macOS.dmg) 由 GitHub 发布，沿用签名与公证检查。未验证复用应用已下载的包。

## Changelog

用 channel-verify 核对更新日志面板。GitHub 当前发布说明共显示 1 个版本，0.2.4 有 5 条。分节标题包括「Fixed」「Removed」。

## 夜扫覆盖

正式版检测 `github:umutcetinkaya/live-translator:stable`，整包 `install:github:umutcetinkaya/live-translator:stable`。本次 `duo verify` 通过，`duo verify-install --full` 整包检查通过，属于首次观测。
