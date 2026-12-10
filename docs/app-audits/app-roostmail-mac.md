# Roost

Bundle ID `app.roostmail.mac`，Developer ID Team `NYL8U8ZXUV`，支持 macOS 15 起的 Apple Silicon 主机。官网 [Roost](https://roostmail.app/) 发布签名 DMG，公开 [Sparkle appcast](https://roostmail.app/appcast.xml) 提供当前版、EdDSA 签名和结构化更新说明。同一 app 可试用或授权，更新 feed 无账户凭证。官网 [历史日志](https://roostmail.app/changelog) 保留更多版本。

## 夜扫覆盖

`sparkle:app.roostmail.mac:stable` 检测公开 appcast，`install:sparkle:app.roostmail.mac:stable` 检查 DMG、载荷身份和 EdDSA 签名。

## 实包观察

2026-12-10 检查 1.6.9（33）及 1.6.10（34）官网 DMG，两包的 ID、签名 Team、feed 和公钥一致。

Apple Silicon macOS 27.2 VM 从 1.6.9 通过 Sparkle 签名 DMG 原地更新到 1.6.10。
