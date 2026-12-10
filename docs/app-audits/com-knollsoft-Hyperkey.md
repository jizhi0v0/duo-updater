# Hyperkey

> 2026-12-10 · S · 官网正式版

## 分发与更新

[旧版 1.56](https://hyperkey.app/downloads/Hyperkey1.56.dmg)和[当前版 1.58](https://hyperkey.app/downloads/Hyperkey1.58.dmg)的 Bundle ID 为 `com.knollsoft.Hyperkey`，Team 为 `XSYZ3E4B7D`。Apple Silicon 真包使用同一个 [Sparkle appcast](https://hyperkey.app/downloads/updates.xml)与 EdDSA 公钥，两个版本均通过严格代码签名与 Gatekeeper 公证检查。

[厂商历史版本](https://hyperkey.app/versions)通过同一官网分发。实包含用于登录启动的后台 launcher。

## 实测

Apple Silicon macOS 27.3 的生产来源链通过 Sparkle 将 1.56（56）检测为可升级到 1.58（58），并判定当前版已是最新。原生更新日志的 1.58 条目显示一条稳定性说明。

## 夜扫覆盖

`sparkle:com.knollsoft.Hyperkey:stable` 登记从官网实包读取的正式版 feed 和 EdDSA 公钥。 `duo verify-install --full --only com.knollsoft.Hyperkey` 已验证正式版完整归档的 EdDSA 签名、应用标识及 Team。
