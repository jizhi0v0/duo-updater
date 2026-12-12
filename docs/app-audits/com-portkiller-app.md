# PortKiller

## 更新检测

[官方发行页](https://github.com/productdevbook/port-killer/releases) 的直装版使用 `com.portkiller.app`。两个版本声明相同的 [Sparkle 源](https://raw.githubusercontent.com/productdevbook/port-killer/main/appcast.xml) 和 EdDSA 公钥。沿用包内更新路径。
Homebrew 托管副本沿用既有来源优先级。

## 历史与实测

2026-12-12 在 Apple Silicon macOS 27.2 VM 核对 3.3.3（226）和 3.4.0（237）两个 DMG。Team 为 `QPH96J479A`，严格验签通过。当前包的最低系统为 15.0。
在 VM 对两个 DMG 运行 channel-verify，Sparkle 对 3.3.3 提供 3.4.0，新版显示已是最新。当前主程序为 universal，两版均通过 Gatekeeper。

旧包 1.0.0（`com.portkiller.app`）未声明更新源或 EdDSA 公钥。没有 Team ID，不能自动替换成已有 Developer ID 的新版，需手动迁移。只对缺失更新源的直装副本补充地址。旧包监控为 `install:sparkle:com.portkiller.app:stable:legacy-no-key`。

## Changelog

GitHub 正式发布说明。实测 39 个版本，3.4.0 含 9 条。保留「🚀 Features」、「🐞 Bug Fixes」、「🏎 Performance」分节。

## 一键安装

旧版命中[完整安装包](https://github.com/productdevbook/port-killer/releases/download/v3.4.0/PortKiller-v3.4.0-macos.dmg)，本次检测未返回差分。

## 夜扫覆盖

整包夜扫解析清单版本并验证归档，结果为 `install:sparkle:com.portkiller.app:stable`。另由 `changelog:com.portkiller.app:stable` 检查日志。

缺失声明时使用的清单地址由 `feed:com.portkiller.app` 单独检查。
