# AirStats

## 更新检测

[官方发行页](https://github.com/byrencheema/airstats/releases) 的直装版使用 `com.airstat.AirStats`。两个版本声明相同的 [Sparkle 源](https://airstats.app/appcast.xml) 和 EdDSA 公钥。沿用包内更新路径。
Homebrew 托管副本沿用既有来源优先级。

## 历史与实测

2026-12-12 在 Apple Silicon macOS 27.2 VM 核对 1.6（11）和 1.7（12）两个 DMG。Team 为 `L77LA4GLFN`，严格验签通过。当前包的最低系统为 14.0。
在 VM 对两个 DMG 运行 channel-verify，Sparkle 对 1.6 提供 1.7，新版显示已是最新。当前主程序为 universal，两版均通过 Gatekeeper。

旧包 1.0（`com.airstat.AirStats`）未声明更新源或 EdDSA 公钥。签名 Team 与当前包一致。只对缺失更新源的直装副本补充地址。旧包监控为 `install:sparkle:com.airstat.AirStats:stable:legacy-no-key`。

VM 另用签名 Release CLI 从已关闭的 1.0 升至 1.7，通过严格验签和公证，复检为最新。

## Changelog

Sparkle 内联发布说明。实测 3 个版本，1.7 含 14 条。保留「New」、「Improved」、「Fixed」分节。

## 一键安装

旧版命中[完整安装包](https://github.com/byrencheema/airstats/releases/download/v1.7/AirStats.dmg)，本次检测未返回差分。

## 夜扫覆盖

整包夜扫解析清单版本并验证归档，结果为 `install:sparkle:com.airstat.AirStats:stable`。

缺失声明时使用的清单地址由 `feed:com.airstat.airstats` 单独检查。
