# SiliconScope

## 更新检测

[官方发行页](https://github.com/kennss/SiliconScope/releases) 的直装版使用 `ai.calidalab.SiliconScope`。两个版本声明相同的 [Sparkle 源](https://github.com/kennss/SiliconScope/releases/latest/download/appcast.xml) 和 EdDSA 公钥。沿用包内更新路径。
Homebrew 托管副本沿用既有来源优先级。

## 历史与实测

2026-12-12 在 Apple Silicon macOS 27.2 VM 核对 4.9.4（4.9.4）和 4.9.5（4.9.5）两个 DMG。Team 为 `8677QL77VJ`，严格验签通过。当前包的最低系统为 14.0。
在 VM 对两个 DMG 运行 channel-verify，Sparkle 对 4.9.4 提供 4.9.5，新版显示已是最新。当前主程序为 arm64，两版均通过 Gatekeeper。

旧包 1.0.2（`ai.calidalab.WhisPlayInfo`）未声明更新源或 EdDSA 公钥。签名 Team 与当前包一致。WhisPlayInfo 与 SiliconScope 共用当期安装包。只对相同团队签名的历史应用允许跨 ID 换包。

1.0.2 与 4.9.4 是实际核对过的旧、新 ID 版本界限，未确定首次改名的发布日期。VM 的签名 Release CLI 对 1.0.2 在关闭和运行两轮均先要求跨大版本确认。确认后换为 4.9.5，原路径不变，备份可见，新包验签和公证通过。运行轮重启后在原路径观察到 SiliconScope 进程，复检已是最新。

## Changelog

从 Sparkle 的 description 提取段落。GitHub 列表的项目符号解析跳过纯段落的新版本，最新只能显示 4.9.0。实测 1 个版本，4.9.5 含 4 条。本版无独立分节标题。

## 一键安装

旧版命中[完整安装包](https://github.com/kennss/SiliconScope/releases/download/v4.9.5/SiliconScope-4.9.5.dmg)，本次检测未返回差分。

## 夜扫覆盖

整包夜扫解析清单版本并验证归档，结果为 `install:sparkle:ai.calidalab.SiliconScope:stable`。另由 `changelog:ai.calidalab.SiliconScope:stable` 检查日志。

WhisPlayInfo 1.0.2 没有 EdDSA 公钥。整包检查按目标包的 ID 验证归档，跨 ID 的实际替换另在 VM 验证。对应的整包检查为 `install:sparkle:ai.calidalab.SiliconScope:stable:legacy-no-key`。

缺失声明时使用的清单地址由 `feed:ai.calidalab.whisplayinfo` 单独检查。
