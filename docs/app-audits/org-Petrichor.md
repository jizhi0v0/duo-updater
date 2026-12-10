# Petrichor

> 2026-12-10 · S · 官网正式版

## 分发与更新

[旧版 1.7.2](https://github.com/kushalpandya/Petrichor/releases/download/v1.7.2/Petrichor-1.7.2-Universal.dmg)和[当前版 1.7.3](https://github.com/kushalpandya/Petrichor/releases/download/v1.7.3/Petrichor-1.7.3-Universal.dmg)的 Bundle ID 为 `org.Petrichor`，Team 为 `B53W6J5RWK`。Apple Silicon 真包使用同一个 [Sparkle appcast](https://kushalpandya.github.io/Petrichor/appcast.xml)与 EdDSA 公钥，两个版本均通过严格代码签名与 Gatekeeper 公证检查。

[厂商 GitHub](https://github.com/kushalpandya/Petrichor/releases)提供通用 DMG。本次使用与 Sparkle 条目对应的通用包。

## 历史与实测

Apple Silicon macOS 27.3 的生产来源链通过 Sparkle 将 1.7.2（172）检测为可升级到 1.7.3（173），并判定当前版已是最新。原生更新日志的 1.7.3 条目保留 Fixes 与 Others 分节。

官网 1.0.0-beta-3 样本使用同一公钥、Team 及 appcast，该副本的 feed 没有独立的 Beta 项，生产来源链检测到正式版 1.7.3。厂商说明 1.7.x 仍支持 macOS 14 与 Intel，下一大版本将以 macOS 15 和 Apple Silicon 为最低要求。

[1.0.0-beta-2 DMG](https://github.com/kushalpandya/Petrichor/releases/tag/v1.0.0-beta-2)的应用 ID 和 Team 与现版一致，包内没有 Sparkle feed 或 EdDSA 公钥。Duo 为这类旧包补用厂商正式版 feed，安装仍通过 Developer ID、Team 和应用标识核验。

## 夜扫覆盖

`sparkle:org.Petrichor:stable` 登记从官网实包读取的正式版 feed 和 EdDSA 公钥。 `duo verify-install --full --only org.Petrichor` 已验证正式版完整归档的 EdDSA 签名、应用标识及 Team。

`feed:org.petrichor` 检查用于旧包的同一公开 feed。`sparkle:org.Petrichor:stable:legacy-no-key` 核验该路径提供的安装包身份。
