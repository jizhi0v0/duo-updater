# 剪映专业版

## 基本信息

- Bundle ID: `com.lemon.lvpro`
- Team ID: `X2JNK7LY8J`
- 观测版本: 11.9.3，官网正式版
- 发布渠道: 官网直装

## 覆盖矩阵

| 发行轨 | 检测 | 结构化日志 | 安装 |
| --- | --- | --- | --- |
| 官网正式版 | VendorProbe | ChangelogRecipe | 厂商签名 DMG |
| 官网 Beta | 识别本地测试轨 | — | 继续由厂商更新 |

## 更新检测

设置接口的 `lastest_stable_url` 提供正式版，文件名含三段产品版本。Beta 样本和正式版共用 Bundle ID 和 Team，样本的 `CFBundleShortVersionString` 为 `11.9.13660`，只有 `CFBundleVersion` 的 `12.0.0-beta6` 表明它属于测试轨。扫描器用后者识别剪映的发行轨，正式版规则因此不会匹配这份 Beta 副本。

## Changelog

从 lastest_stable_update_content 提取公告中的版本号与更新条目。

## 一键安装

官网 universal DMG。正式版资产字段独立于测试版和按设备分配的通用字段。

## 夜扫覆盖

VendorProbe、安装包扫描使用 `vendor:com.lemon.lvpro:stable` 和 `install:vendor:com.lemon.lvpro:stable`。日志由 ChangelogRecipeRegistry 枚举。

## 历史与实测

2026-12-07 对官网下载样本做了只读包检查，严格签名通过。分诊时生产检测无应答。

2026-12-07 在 Apple Silicon macOS 27.2（26B123）VM 用签名 Release CLI，官网测试副本从 `11.9.2` 原位升级至 `11.9.3`，`duo install` 返回 `installed` 和 `applied: true`。

升级后生产检测报告已是最新。VM 的独立安装包夜扫对设置接口或 CDN 的重试仍遇 TLS 错误，实际升级使用的官网包通过生产安装校验。
