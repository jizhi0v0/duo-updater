# Spokenly

> 2026-12-10 · S · 官网正式版

## 分发与更新

[旧版 2.36.7](https://cdn.spokenly.app/releases/macos/Spokenly-2.36.7.zip)和[当前版 2.36.8](https://cdn.spokenly.app/releases/macos/Spokenly-2.36.8.zip)的 Bundle ID 为 `app.spokenly`，Team 为 `E225268FKL`。Apple Silicon 真包使用同一个 [Sparkle appcast](https://spokenly.app/appcast.xml)与 EdDSA 公钥，两个版本均通过严格代码签名与 Gatekeeper 公证检查。

当前实包含后台登录启动组件。官网测试使用关闭状态的 App。

## 实测

Apple Silicon macOS 27.3 的生产来源链通过 Sparkle 将 2.36.7（11044）检测为可升级到 2.36.8（11048），并判定当前版已是最新。原生更新日志的 2.36.8 条目含三项。

厂商同时提供 [Mac App Store 版](https://apps.apple.com/app/id6740315592)。商店副本走商店更新，夜扫覆盖 [官网 macOS 发行版](https://spokenly.app/releases/macos)。

## 夜扫覆盖

`sparkle:app.spokenly:stable` 登记从官网实包读取的正式版 feed 和 EdDSA 公钥。 `duo verify-install --full --only app.spokenly` 已验证正式版完整归档的 EdDSA 签名、应用标识及 Team。
