# 阿里云盘（aDrive）

## 覆盖

官网桌面正式版为 `com.alicloud.smartdrive`，Team ID 为 `94F2JS8SWX`。官网分别发布 Apple 芯片和 Intel DMG。Duo 在 Apple 芯片主机使用官网下载页的 Apple 芯片包。由 Homebrew 管理的 `adrive` 继续沿用 Brew 更新路径。中国区 App Store 移动版也使用 `com.alicloud.smartdrive`，由 App Store 更新链处理。

- **检测**。实包的 Electron provider 地址留空。厂商自己的版本 JSON 指向同一营销版本，官网下载页的 `app_mac_arm64_download_link` 同时给出版本和完整 DMG。当前样本的包名对应 `CFBundleShortVersionString`。
- **安装**。获取同一字段的 DMG，使用官网 Referer，通过现有的 Bundle ID 和 Team ID 校验。该路由覆盖可替换的同签名官网副本。
- **结构化日志**。下载页没有逐版说明，Apple 商店的移动端说明与官网桌面发行分开。公开 Mac 清单未提供该版逐版正文。

[官网下载页](https://www.alipan.com/download) · [应用自身版本入口](https://www.alipan.com/desktop/version/update.json) · [Homebrew](https://formulae.brew.sh/cask/adrive) · [App Store](https://apps.apple.com/cn/app/id1494661473)

## 历史与实测

2026-12-07，在 Apple Silicon macOS 27.2（26B123）VM 检查了官网 ARM DMG 中的 aDrive 6.9.3（6.9.3.1）。整包深度严格签名校验通过，Gatekeeper 判定为 Developer ID，签名团队为 `94F2JS8SWX`。当前官网包可完整下载。历史 cask 记录里的 6.9.1、6.9.0 和 6.8.7 Apple 芯片 DMG 返回 `403 InvalidObjectState`，CDN 响应标记为 Archive。[官网 Apple 芯片版 6.9.1 的存档](https://web.archive.org/web/20251210025119id_/https://cdn.aliyundrive.net/downloads/apps/desktop/aDrive-6.9.1-arm64.dmg) 的 SHA-256 与[当期 Homebrew cask](https://github.com/Homebrew/homebrew-cask/blob/cf7e63d8dd7da8d0299997cd516d99d6923275db/Casks/a/adrive.rb) 一致。6.9.1（6.9.1.1）通过严格签名校验。签名 Duo CLI 完成 6.9.1 → 6.9.3 原位升级，Team ID 保持一致，升级后整包深度严格验签通过，复查显示已是最新版。

## 夜扫覆盖

官网 Apple 芯片正式版由配方自动枚举 `vendor:com.alicloud.smartdrive:stable` 和 `install:vendor:com.alicloud.smartdrive:stable`。官网/公开清单按营销版本发布，构建号单独变化时的覆盖未获实包证据。安装包夜扫下载 176.3 MB，Bundle ID 与 Team ID 通过检查，无告警。
