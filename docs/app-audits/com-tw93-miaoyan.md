# MiaoYan

> 2026-12-10 · S · 官网正式版

## 分发与更新

[旧版 4.13.0](https://github.com/tw93/MiaoYan/releases/download/V4.13.0/MiaoYan_V4.13.0.zip)和[当前版 4.14.0](https://github.com/tw93/MiaoYan/releases/download/V4.14.0/MiaoYan_V4.14.0.zip)的 Bundle ID 为 `com.tw93.miaoyan`，Team 为 `5EH69Y5X38`。Apple Silicon 真包使用同一个 [Sparkle appcast](https://miaoyan.app/appcast.xml)与 EdDSA 公钥，两个版本均通过严格代码签名与 Gatekeeper 公证检查。

[厂商也通过 Mac App Store 分发](https://miaoyan.app/releases/)。商店副本走商店更新，以下实包及夜扫查验范围为 GitHub 正式版。

## 历史与实测

Apple Silicon macOS 27.3 的生产来源链通过 Sparkle 将 4.13.0（4.13.0）检测为可升级到 4.14.0（4.14.0），并判定当前版已是最新。原生更新日志的 4.14.0 条目含六项。

## 早期直装副本

[V2.4.5 发行 DMG](https://github.com/tw93/MiaoYan/releases/tag/V2.4.5)实际包含 2.4.6，已使用 `com.tw93.miaoyan`，Team 与现版一致，但内置的 Sparkle 公钥早于本次登记的公钥。[V2.5.0 发行 DMG](https://github.com/tw93/MiaoYan/releases/tag/V2.5.0)实际包含 2.5.2，使用现行标识和公钥，采用 ad-hoc 签名。两个实包均从自身声明的 feed 检测到 4.14.0。2.4.6 通过 `codesign --verify --deep --strict`，Gatekeeper 返回 `CSSMERR_TP_CERT_REVOKED`。这组用户应安装厂商当前签名的官网包。2.5.2 在 VM 中确认跨大版本后，被签名类型检查拒绝，旧包的版本、签名与 inode 均保留。正式版夜扫使用现行公钥，只涵盖当前发行路径。

[0.2.0](https://github.com/tw93/MiaoYan/releases/tag/V0.2.0)为 64 位 Intel 包，标识为 `com.tw93.MiaoYan`。它声明的 Vercel feed 已返回 404，Gatekeeper 也报告证书吊销。[0.3.1](https://github.com/tw93/MiaoYan/releases/tag/V0.3.1)声明了另一个同样返回 404 的 Vercel feed。旧标识副本使用 GitHub Releases 检测更新，用户从厂商发布页手动换包。

## 夜扫覆盖

`sparkle:com.tw93.miaoyan:stable` 登记从官网实包读取的正式版 feed 和 EdDSA 公钥。 `duo verify-install --full --only com.tw93.miaoyan` 已验证正式版完整归档的 EdDSA 签名、应用标识及 Team。

`github:tw93/MiaoYan:stable` 检查旧标识副本的 GitHub 版本源。此路径保留手动安装。
