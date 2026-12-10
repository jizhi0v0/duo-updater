# Crisp

> 2026-12-10 · S · 官网正式版

## 分发与更新

[旧版 1.8.0](https://github.com/didriksg/Crisp/releases/download/v1.8.0/Crisp.dmg)和[当前版 1.8.1](https://github.com/didriksg/Crisp/releases/download/v1.8.1/Crisp.dmg)的 Bundle ID 为 `com.crisp.app`，Team 为 `HQHWD6JXX7`。Apple Silicon 真包使用同一个 [Sparkle appcast](https://crispmac.app/appcast.xml)与 EdDSA 公钥，两个版本均通过严格代码签名与 Gatekeeper 公证检查。

厂商发行渠道是[官网与 GitHub](https://github.com/didriksg/Crisp)。官网下载包的应用内含 crispctl，夜扫按桌面 App 核对完整 DMG。

## 历史与实测

Apple Silicon macOS 27.3 的生产来源链通过 Sparkle 将 1.8.0（1.8.0）检测为可升级到 1.8.1（1.8.1），并判定当前版已是最新。原生更新日志保留 Changed、New 和 Fixed 等章节。

官网 1.7.1 DMG 样本使用相同的应用 ID、Team、feed 和公钥，在 Apple Silicon 上检测到 1.8.1。

[1.4.1 DMG](https://github.com/didriksg/Crisp/releases/tag/v1.4.1)的应用 ID 和 Team 与现版一致，包内没有 Sparkle feed 或 EdDSA 公钥。Duo 为这类旧包补用厂商正式版 feed，安装仍通过 Developer ID、Team 和应用标识核验。

[1.0.0](https://github.com/didriksg/Crisp/releases/tag/v1.0.0) 使用独立的整数构建号 `2`，后期的 `1.8.1` 使用版本号作为构建号。早期整数构建号副本按版本号检测到更新，用户从厂商发布页手动更换。

## 夜扫覆盖

`sparkle:com.crisp.app:stable` 登记从官网实包读取的正式版 feed 和 EdDSA 公钥。新版要求签名 appcast。`duo verify-install --full --only com.crisp.app` 用该公钥检查 appcast 和完整安装归档，并核验应用标识及 Team。

`feed:com.crisp.app` 检查用于旧包的同一公开 feed。`sparkle:com.crisp.app:stable:legacy-no-key` 核验该路径提供的安装包身份。
