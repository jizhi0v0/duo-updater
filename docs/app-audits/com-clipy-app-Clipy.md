# Clipy

## 更新检测

[官方发行页](https://github.com/Clipy/Clipy/releases) 的直装版使用 `com.clipy-app.Clipy`。两个版本声明相同的 [Sparkle 源](https://clipy-app.com/appcast.xml) 和 EdDSA 公钥。沿用包内更新路径。
Homebrew 托管副本沿用既有来源优先级。

## 实包验证

2026-12-12 在 Apple Silicon macOS 27.2 VM 核对 1.4.1（1.4.1）和 1.4.2（1.4.2）两个 DMG。Team 为 `BBCHAJ584H`，严格验签通过。当前包的最低系统为 13.0。
在 VM 对两个 DMG 运行 channel-verify，Sparkle 对 1.4.1 提供 1.4.2，新版显示已是最新。当前主程序为 universal，两版均通过 Gatekeeper。

## Changelog

保留[官方说明页](https://clipy-app.com/releasenotes/1.4.2.en.html)。从 1.3.0 之前升级的用户应先导出片段，以防数据库迁移失败。GitHub 的项目列表会丢失这段正文，故未用结构化列表覆盖网页。

## 一键安装

旧版命中[完整安装包](https://github.com/Clipy/Clipy/releases/download/1.4.2/Clipy_1.4.2.dmg)，本次检测未返回差分。

## 夜扫覆盖

整包夜扫解析清单版本并验证归档，结果为 `install:sparkle:com.clipy-app.Clipy:stable`。

1.2.1 没有 EdDSA 公钥。此版使用 SUPublicDSAKeyFile。对应的整包检查为 `install:sparkle:com.clipy-app.Clipy:stable:legacy-no-key`。
