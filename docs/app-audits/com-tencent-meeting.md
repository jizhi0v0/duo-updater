# 腾讯会议

## 基本信息

- Bundle ID: `com.tencent.meeting`
- Team ID: `88L2Q4487U`
- 观测版本: 3.49.4（405），官网正式版
- 发布渠道: 官网直装

## 覆盖矩阵

| 发行轨 | 检测 | 结构化日志 | 安装 |
| --- | --- | --- | --- |
| 官网正式版 | VendorProbe | ChangelogRecipe | 厂商签名 DMG |

## 更新检测

官网渠道 0300000000 的 arm64 下载接口。用安装包名的三段产品版本，构建号独立回落。

## Changelog

帮助中心的腾讯会议 macOS 面板，官网发布包可能先于日志。

## 一键安装

官网 arm64 DMG。

## 夜扫覆盖

VendorProbe、安装包扫描使用 `vendor:com.tencent.meeting:stable` 和 `install:vendor:com.tencent.meeting:stable`。日志由 ChangelogRecipeRegistry 枚举。

## 历史与实测

2026-12-07 对官网下载样本做了只读包检查，严格签名通过。分诊时生产检测无应答。

2026-12-07 在 Apple Silicon macOS 27.2（26B123）VM 用签名 Release CLI，官网测试副本从 `3.48.1` 原位升级至 `3.49.4`，`duo install` 返回 `installed` 和 `applied: true`。
