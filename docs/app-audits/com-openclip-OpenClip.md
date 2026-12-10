# OpenClip

Bundle ID `com.openclip.OpenClip`。官方 [GitHub Releases](https://github.com/ganeshmshetty/openclip/releases) 和 [Homebrew tap](https://github.com/ganeshmshetty/homebrew-tap) 发布 macOS 安装包。直装版自 1.0.0 声明同一 Sparkle feed 和 EdDSA 公钥。公开 appcast 提供稳定版更新、签名 ZIP 和结构化 Markdown。历史 1.8.0-beta.1 包也指向同一个 feed，随 feed 接收稳定版本。Homebrew 所有的副本走 cask。

早期 ad-hoc 签名包可通过 feed 检测和显示发布说明，跨签名类型由安装器拒绝，用户可从官方 Releases 手动更新。当前 Developer ID Team 为 `C24QP73SQM`。

## 夜扫覆盖

`sparkle:com.openclip.OpenClip:stable` 检测公开 appcast，`install:sparkle:com.openclip.OpenClip:stable` 检查 ZIP、载荷身份和 EdDSA 签名。历史 beta 共享公开 feed 和公钥，当前 feed 没有独立 beta 安装资产。

## 实包观察

2026-12-10 检查 1.0.0、1.8.0-beta.1、1.11.0、1.12.0。四份包的 Bundle ID、feed 和公钥一致。

Apple Silicon macOS 27.2 VM 中，1.11.0 和 1.8.0-beta.1 均通过 Sparkle 签名 ZIP 原地更新到 1.12.0。
