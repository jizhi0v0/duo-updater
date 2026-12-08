# 汽水音乐

## 覆盖

官网 Mac 版 `com.soda.music` 从官网下载设置读 `darwin.arm64` 的版本和 DMG。App Store 的条目共用 Bundle ID，由商店更新。Apple 芯片官网下载的是完整安装包。厂商自更新 feed 另有 ZIP，官网配置的 SHA-256 对应该 ZIP，当前 feed 的日志字段为空。这里使用官网 Apple 芯片 DMG 的 macOS 签名和 Team 校验。

[官网下载](https://www.qishui.com/download) · [官网设置](https://is.snssdk.com/service/settings/v3/?caller_name=luna_home_page) · [App Store](https://apps.apple.com/cn/app/id1605585211?platform=mac)

## 历史与实测

2026-12-08，Apple Silicon VM 解包官网 3.9.0 arm64 DMG 和更新 ZIP，两者 app 均为 3.9.0（1877），Team 为 `JH23ZR9LF5`，通过严格签名和 Gatekeeper 检查。设置中的摘要匹配 ZIP。

签名版 Duo 在 VM 将官网 2.1.0 原位更新为 3.9.0，复检判为最新。VM 默认网络路由对下载域名的 TLS 握手失败。仅在 VM 临时将同一 CDN 域名解析到经 TLS 验证的公网地址后重跑通过，测试结束后恢复网络设置。

## 夜扫覆盖

`duo verify` 枚举 `vendor:com.soda.music:stable`。Apple Silicon VM 的 `verify-install --full` 通过，检测了官网 3.9.0 arm64 DMG。
