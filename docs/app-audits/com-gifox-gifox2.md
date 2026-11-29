# Gifox 2

## 分发和更新渠道

| 副本 | 检测、一键升级和更新日志 |
|---|---|
| 官网 Gifox 2 正式版 | 补全应用运行时构造的正式 Sparkle feed。要求官网副本的公钥，排除带 Setapp 分发标识的副本。安装使用 appcast 的 Ed25519 签名，并核对下载包 ID 与构建号。更新日志取官网逐版记录。 |
| 官网 Gifox 2 开启 Beta | Duo 检查其可用的正式版。此次核对时查询开启与关闭预发布的公共 feed 均返回同一组正式包，单独的 Beta 发布由应用内更新器处理。 |
| 官网原版 Gifox | 1.6.1 的 ID 为 `com.gifox.gifox`，与 2.x 的 `com.gifox.gifox2` 不同。原版及付费大版本迁移由厂商处理。 |
| Mac App Store、Setapp | 由各自的商店管理。厂商说明直装、Mac App Store、Setapp 许可证各自独立。 |
| Homebrew `gifox` | Cask 指向官网下载包，由已有 Homebrew 所有权策略处理。 |

公共 feed 同时列出 Gifox 1 和 Gifox 2。Duo 按 Gifox 2 的 bundle ID 应用同一规则，只接受未标预发布且 2.x 展示版本与构建号逐段对应的条目，安装前核对签名包内的构建号。厂商为 Gifox 3 公布了不同的授权方案，跨代升级由厂商处理。 [分发与许可](https://gifox.app/docs/getting-started) · [Gifox 3 公告](https://gifox.app/gifox-3) · [正式 feed](https://gifox.app/sparkle?prereleases=false) · [发布记录](https://gifox.app/changelog)

## 历史与实测

2026-11-29 在 Apple Silicon macOS 27.2 VM 从官网核对 2.1.4、2.6.5、2.9.0 和 2.10.0。2.1.4 为 x86_64，其余三版为 universal。四版的 Team 均为 `XMV2TR3XRX`，使用同一 Ed25519 公钥，均未在 Info.plist 声明 `SUFeedURL`。2.1.4、2.9.0 和 2.10.0 通过严格签名检查与 Gatekeeper 公证。已核对原版 1.6.1 的不同 ID。官网早期 2.0.0 链接在本次尝试中返回 403。

签名 Release CLI 从官网把 2.9.0/020900.00 原地升级到 2.10.0/021000.00。appcast 的营销版本写为 `2.10.0+0`，完整下载的签名包报告 `2.10.0`，构建号一致，安装后复查为最新。

## 夜扫覆盖

- `feed:com.gifox.gifox2` 检查补全的官网正式 feed。
- `sparkle:com.gifox.gifox2:stable` 和 `install:sparkle:com.gifox.gifox2:stable` 检查正式发布与签名 DMG。
- `changelog:com.gifox.gifox2:-` 检查官网逐版记录。
