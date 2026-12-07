# 企业微信

## 基本信息

- Bundle ID: `com.tencent.WeWorkMac`
- Team ID: `88L2Q4487U`
- 观测版本: 5.0.16（95149），官网正式版
- 发布渠道: 官网直装

## 覆盖矩阵

| 发行轨 | 检测 | 结构化日志 | 安装 |
| --- | --- | --- | --- |
| 官网正式版 | VendorProbe | ChangelogRecipe | 厂商签名 DMG |

## 更新检测

官网 mac_arm64 下载跳转；以三段产品版本比较。

## Changelog

官网首页的版本、发布日期与更新条目。

## 一键安装

官网 arm64 DMG。

## 夜扫覆盖

VendorProbe、安装包扫描使用 `vendor:com.tencent.WeWorkMac:stable` 和 `install:vendor:com.tencent.WeWorkMac:stable`。日志由 ChangelogRecipeRegistry 枚举。

## 历史与实测

2026-12-07 对官网下载样本做了只读包检查，严格签名通过。分诊时生产检测无应答。
