# 哔哩哔哩

## 覆盖

官网桌面正式版使用 `com.bilibili.bilibiliPC`，发行签名团队为 `746845GC96`。安装包为 universal DMG，同时包含 arm64 和 x86_64。Homebrew 的 `bilibili` cask 指向同一个官方 DMG，实际由 Homebrew 管理的副本继续走 Brew 更新源。中国区 App Store 提供可在 Apple 芯片 Mac 上运行的 iPad 版，bundle ID 为 `tv.danmaku.bilianime`，由商店独立更新。

- **检测**。官网包的 `app-update.yml` 指向 `api.bilibili.com/x/elec-frontend/update/`。其 `latest-mac.yml` 的 `version` 与 `CFBundleShortVersionString` 一致，安装包里的四段构建号单独保留。
- **一键更新**。清单内的相对 ZIP 和 DMG 地址会重定向到 CDN 上不存在的对象。配方使用下载中心的固定 DMG 地址，绑定清单中同一版本的 DMG SHA-512。固定地址的内容独立轮换，下载时的摘要校验会拒绝另一版本或另一打包的内容。
- **结构化日志**。从 Mac 清单的 `news` 字段读取当前版本的官方说明，版本和日期来自同一份清单。这个公开入口只保留当期说明。

[官方下载中心](https://app.bilibili.com/) · [Mac 正式版清单](https://api.bilibili.com/x/elec-frontend/update/latest-mac.yml) · [Homebrew Cask](https://formulae.brew.sh/cask/bilibili) · [App Store iPad 版](https://apps.apple.com/cn/app/id736536022?platform=mac)

## 历史与实测

2026-12-07 在 Apple Silicon macOS 27.2（26B123）检查官网 1.21.0（1.21.0.5283）。包内应用通过严格签名校验，Gatekeeper 确认为公证版。官网 DMG 的 SHA-512 与 12 月 4 日清单中的 DMG 条目一致，ZIP 摘要另列。两种相对资产均重定向到 `dl.hdslb.com/mobile/pack/bili_win/32600494/public/`。以浏览器 UA 和官方下载中心 Referer 复查，CDN 返回 `404 NoSuchKey`。官网下载中心的固定 DMG 地址在宿主以 Duo 的请求 UA 验证了 HEAD、Range 和整包下载，整包摘要与清单一致。

从 [官网 DMG 2026-09-24 存档](https://web.archive.org/web/20260924120605id_/https://dl.hdslb.com/mobile/fixed/pc_electron_mac/bili_mac.dmg) 取回 1.19.0（1.19.0.5063）。旧包通过严格签名校验，Team ID 与 1.21.0 相同。签名 Duo CLI 完成 1.19.0 → 1.21.0 原位升级，升级后的构建号为 1.21.0.5283，整包深度严格验签通过，复查显示已是最新版。

## 夜扫覆盖

正式版检测、日志与安装包由配方注册自动枚举，安装目标为 `install:vendor:com.bilibili.bilibiliPC:stable`。已核查的官网与 bundle 只公布稳定清单，试探的 `beta-mac.yml` 返回 404。清单只提供营销版本，无法识别同一营销版本内的构建差异。安装包夜扫下载 191.6 MB，清单摘要及签名身份均通过，无告警。
