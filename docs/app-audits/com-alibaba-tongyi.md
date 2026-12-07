# 千问（Qianwen）

## 覆盖

官网桌面正式版为 `com.alibaba.tongyi`，Team ID 为 `8T9NQJXDU3`，发布 universal DMG。Homebrew 的 `qianwen` cask 也使用官网包。Mac App Store 版使用同一 bundle ID，Duo 根据商店来源走 App Store 更新链。千问输入法、千问办公和千问夸克版各有自己的下载入口。

- **检测**。两份官网包的 `app-update.yml` 都为 generic provider，且 URL 为空。Duo 读取官网下载中心 `HTML_GLOBAL_CONFIG.download.mac`，用安装包名中的四段号比较 `CFBundleVersion`，用前三段展示。网站聊天页曾提供更旧的 2.3.1。
- **安装**。取同一个 Mac 字段的完整签名 DMG，沿用 Vendor 安装时的 Bundle ID 和 Team ID 校验。
- **结构化日志**。下载页无逐版正文。厂商的 App Store 说明属于商店发行，未用来填充官网包的日志。

[官网下载中心](https://www.qianwen.com/download) · [旧版官网下载入口](https://www.qianwen.com/chat/) · [Homebrew](https://formulae.brew.sh/cask/qianwen) · [Mac App Store](https://apps.apple.com/cn/app/id6752689384?mt=12)

## 历史与实测

2026-12-07，Apple Silicon macOS 27.2（26B123）VM 只读挂载官网 2.3.1（2.3.1.2602272247）和 2.3.2（2.3.2.2603032246）。两份均通过整包深度严格签名校验，2.3.2 的 Gatekeeper 评估为 `Notarized Developer ID`。两份包的 Bundle ID、Team ID 和空 Electron feed 一致。签名 Duo CLI 完成 2.3.1 → 2.3.2 原位升级。升级后构建号为 2.3.2.2603032246，深度严格验签通过，复查显示已是最新版。

## 夜扫覆盖

官网正式版由配方自动枚举 `vendor:com.alibaba.tongyi:stable` 和 `install:vendor:com.alibaba.tongyi:stable`。下载中心列出单个 Mac 发行件，另有 Windows 和鸿蒙桌面包。抽样官网包未取得单独的 Mac 实验轨。 安装包夜扫下载 210.0 MB，Bundle ID 与 Team ID 通过检查，无告警。
