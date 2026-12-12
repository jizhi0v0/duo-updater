# Peel

## 更新检测

[官方发行页](https://github.com/TuguiDragos/Peel/releases) 的直装版使用 `com.tuguidragos.Peel`。两个版本声明相同的 [Sparkle 源](https://github.com/TuguiDragos/Peel/releases/latest/download/appcast.xml) 和 EdDSA 公钥。沿用包内更新路径。
Homebrew 托管副本沿用既有来源优先级。

## 历史与实测

2026-12-12 在 Apple Silicon macOS 27.2 VM 核对 1.4.0（261121）和 1.4.1（261127）两个 DMG。Team 为 `6R6J264YA2`，严格验签通过。当前包的最低系统为 26.0。
在 VM 对两个 DMG 运行 channel-verify，Sparkle 对 1.4.0 提供 1.4.1，新版显示已是最新。当前主程序为 universal，两版均通过 Gatekeeper。

旧包 1.0.1（`com.tuguidragos.Peel`）未声明更新源或 EdDSA 公钥。签名 Team 与当前包一致。只对缺失更新源的直装副本补充地址。旧包监控为 `install:sparkle:com.tuguidragos.Peel:stable:legacy-no-key`。

1.0.1 的原始镜像在严格验签时报资源叉或 Finder 信息问题，只核验了更新检测，未运行该版本。

## Changelog

Sparkle 内联发布说明。实测 1 个版本，1.4.1 含 35 条。保留「Changed」、「Settings」、「Fixed」、「Finder」等分节。

## 一键安装

旧版命中[完整安装包](https://github.com/TuguiDragos/Peel/releases/download/v1.4.1/Peel-1.4.1.dmg)，本次检测未返回差分。包内有 Peel.Helper 的 LaunchDaemon 声明。未验证已启用的辅助进程。

## 夜扫覆盖

整包夜扫解析清单版本并验证归档，结果为 `install:sparkle:com.tuguidragos.Peel:stable`。

缺失声明时使用的清单地址由 `feed:com.tuguidragos.peel` 单独检查。
