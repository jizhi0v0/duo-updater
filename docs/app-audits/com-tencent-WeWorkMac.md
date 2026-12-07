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

从官网简体中文首页提取版本、发布日期与更新条目。VM 复现英语请求收到无日志的英文首页，显式请求简体中文后可取到 5.0.16 的日志。

## 一键安装

官网 arm64 DMG。

## 夜扫覆盖

VendorProbe、安装包扫描使用 `vendor:com.tencent.WeWorkMac:stable` 和 `install:vendor:com.tencent.WeWorkMac:stable`。日志由 ChangelogRecipeRegistry 枚举。

## 历史与实测

2026-12-07 对官网下载样本做了只读包检查，严格签名通过。分诊时生产检测无应答。

2026-12-07 在 Apple Silicon macOS 27.2（26B123）VM 用签名 Release CLI，官网测试副本从 `5.0.13` 原位升级至 `5.0.16`，`duo install` 返回 `installed` 和 `applied: true`。
