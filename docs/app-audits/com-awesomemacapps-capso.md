# Capso

## 更新检测

[官方发行页](https://github.com/lzhgus/Capso/releases) 的直装版使用 `com.awesomemacapps.capso`。两个版本声明相同的 [Sparkle 源](https://lzhgus.github.io/Capso/appcast.xml) 和 EdDSA 公钥。沿用包内更新路径。
Homebrew 托管副本沿用既有来源优先级。

## 历史与实测

2026-12-12 在 Apple Silicon macOS 27.2 VM 核对 1.2.11（72）和 1.2.12（73）两个 DMG。Team 为 `T247WTJV77`，严格验签通过。当前包的最低系统为 15.0。
在 VM 对两个 DMG 运行 channel-verify，Sparkle 对 1.2.11 提供 1.2.12，新版显示已是最新。当前主程序为 universal，两版均通过 Gatekeeper。

旧包 0.1.0（`com.awesomemacapps.capso`）未声明更新源或 EdDSA 公钥。签名 Team 与当前包一致。只对缺失更新源的直装副本补充地址。旧包监控为 `install:sparkle:com.awesomemacapps.capso:stable:legacy-no-key`。

VM 另用签名 Release CLI 从已关闭的 0.1.0 升至 1.2.12，通过严格验签和公证，复检为最新。

## Changelog

GitHub 正式发布说明。实测 40 个版本，1.2.12 含 2 条。本版无独立分节标题。

## 一键安装

旧版命中[完整安装包](https://github.com/lzhgus/Capso/releases/download/v1.2.12/Capso-1.2.12.dmg)，本次检测未返回差分。

## 夜扫覆盖

整包夜扫解析清单版本并验证归档，结果为 `install:sparkle:com.awesomemacapps.capso:stable`。另由 `changelog:com.awesomemacapps.capso:stable` 检查日志。

缺失声明时使用的清单地址由 `feed:com.awesomemacapps.capso` 单独检查。
