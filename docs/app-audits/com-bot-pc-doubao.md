# 豆包（Doubao）

## 基本信息

- 官网 macOS 客户端 `Doubao.app`，Bundle ID `com.bot.pc.doubao`，Team ID `96L78H6LMH`。
- 官网分发 arm64、universal 和 x64 DMG。观测的 arm64 包要求 macOS 12.0 或更新版本。
- 豆包输入法有独立的 [Bundle ID 和接入规则](com-bytedance-inputmethod-doubaoime.md)。应用包内的浏览器、链接路由器和 Finder 扩展随父包分发。

## 覆盖矩阵

| 安装副本 | VendorProbe | 结构化更新日志 |
| --- | --- | --- |
| 官网正式版，Apple Silicon | ✓ 一键 DMG | ✓ 官网最新版本说明 |

发布设置返回官网面向所有用户提供的 Mac 版本。DuoUpdater 使用 Apple Silicon 完整包。厂商自更新分配规则与其他发布轨的包内识别字段待确认。

## 更新检测与安装

[官网设置接口](https://www.doubao.com/service/settings/v3/?device_platform=web&brand=doubao&aid=582465) 的 `saman_update_address.version` 与父包的 `CFBundleShortVersionString` 一致。只有同一对象的 `mac_arm64_url` 路径和文件名均指向该版本时才报价。这样也隔离了同一对象里可能落后一版的 Windows 资产。

官网 Apple Silicon 完整 DMG 内有签名的 `Doubao.app`。浏览器、链接路由器、Finder 扩展和自更新程序均位于父包内。复用 Duo 的 DMG 解包和签名、Bundle ID、Team ID 与架构校验。

## Changelog

使用同一对象的 `release_note` 生成当前版本的结构化条目。该端点仅公开最新版本说明，未返回发布时间与历史版本说明。

## 夜扫覆盖

- 版本源自动登记为 `vendor:com.bot.pc.doubao:stable`，完整 DMG 为 `install:vendor:com.bot.pc.doubao:stable`。
- 结构化说明自动登记为 `changelog:com.bot.pc.doubao:-`。联机核对同一响应的版本、资产及版本说明。

## 历史与实测

2026-12-07，官网设置返回 `2.38.20` 和一条「修复了一些问题」。Windows 两个安装器字段仍为 `2.37.18`。Apple Silicon 完整包的两个版本字段均为 `2.38.20`，Bundle ID 与 Team ID 见上。包内应用通过严格签名校验，Gatekeeper 识别为 Notarized Developer ID。

前一个 [官网 universal DMG](https://lf-flow-web-cdn.doubao.com/obj/flow-doubao/doubao_pc/2.37.18/Doubao_universal_2.37.18.dmg) 的 SHA-256 与 [历史 cask](https://github.com/Homebrew/homebrew-cask/blob/60a433ccba94228a3ebb87ea26acad974775a1b0/Casks/d/doubao.rb) 一致。其 bundle 两个版本字段均为 `2.37.18`，与新版的 Bundle ID 和 Team ID 连续，应用的公证票据有效。

2026-12-07 在 Apple Silicon macOS 27.2（26B123）VM 用签名 Release CLI，官网测试副本从 `2.37.18` 原位升级至 `2.38.20`，`duo install` 返回 `installed` 和 `applied: true`。
