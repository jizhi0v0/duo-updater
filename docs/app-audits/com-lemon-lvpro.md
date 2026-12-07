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

## 更新检测

设置接口的 lastest_stable_url，发布版文件名含三段产品版本。

## Changelog

从 lastest_stable_update_content 提取公告中的版本号与更新条目。

## 一键安装

官网 universal DMG。正式版资产字段独立于测试版和按设备分配的通用字段。

## 夜扫覆盖

VendorProbe、安装包扫描使用 `vendor:com.lemon.lvpro:stable` 和 `install:vendor:com.lemon.lvpro:stable`。日志由 ChangelogRecipeRegistry 枚举。

## 历史与实测

2026-12-07 对官网下载样本做了只读包检查，严格签名通过。分诊时生产检测无应答。
