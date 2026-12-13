# 我来 wolai

## 覆盖范围

[客户端下载页](https://www.wolai.com/downloads)和 [Homebrew wolai](https://formulae.brew.sh/cask/wolai) 均有 Mac 版。直装 arm64 应用的 Bundle ID 为 `com.wolai.app`，Team ID 为 `VVFT9HB8RN`。Homebrew 管理的安装由其自身接管。未发现按授权状态或 macOS 版本拆分的正式版下载，1.3.7 最低系统为 10.13。

## 更新检测与一键安装

应用内 `app-update.yml` 指向 `https://cdn.wostatic.cn/dist/installers/`，没有自定义 channel。Duo 的 Electron 源读取 [latest-mac.yml](https://cdn.wostatic.cn/dist/installers/latest-mac.yml)，使用营销版本比较。清单同时列出 ZIP、DMG 和不同的架构，选用 arm64 整包 ZIP 及对应的 SHA-512。未见差分条目。

## Changelog

正式清单未提供版本说明。未找到按 Mac 客户端版本列出的公开日志。

## 历史测试版

[Beta 清单](https://cdn.wostatic.cn/dist/installers/beta-mac.yml) 停留在 2023-10-17 发布的 1.2.8-beta.2。其 Universal ZIP 中的应用和正式版共享 Bundle ID，短版本保留 `-beta.2`，`app-update.yml` 明确写有 `channel: beta`。两轨分别读取自己的清单。正式版未指定 channel，夜扫使用默认名称 `latest`。

## 真包验证

2026-12-13，Apple Silicon macOS 27.2 VM 验证 Beta 1.2.8-beta.2 的 Universal DMG 与正式版 1.3.7（1.3.7.261123438）的 arm64 DMG，签名与公证均通过。两者 Team 相同。`channel-verify --expect beta` 实测 Beta 选择同轨 Universal ZIP 并判为最新，日志面板无版本说明。

正式版 1.2.8（1.2.8.231019589）使用同一 Team，严格验签与公证通过。实测检测到 1.3.7，选中 `wolai-1.3.7-arm64-mac.zip`，没有误走同名产品的 Beta 清单。

官网的 [下载配置](https://cdn.wostatic.cn/dist/installers/electron-versions.json) 给出 Mac 1.3.5，正式版应用自己的清单公布 1.3.7 且带有 `stagingPercentage: 0`。Duo 读取公开清单，不判断单台设备在厂商分批推送中的资格。

## 夜扫覆盖

`AuditedUpdateFeeds` 分别登记 `electron:com.wolai.app:stable` 与 `electron:com.wolai.app:beta`，由 `duo verify-install --full --only com.wolai.app` 检查 `install:electron:com.wolai.app:stable` 与 `install:electron:com.wolai.app:beta`。
