# QQ

## 基本信息

- Bundle ID: `com.tencent.qq`
- Team ID: `FN2V63AD2J`
- 观测版本: 7.0.5（55173），官网正式版
- 发布渠道: 官网直装

## 覆盖矩阵

| 发行轨 | 检测 | 结构化日志 | 安装 |
| --- | --- | --- | --- |
| 官网正式版 | VendorProbe | ChangelogRecipe | 厂商签名 DMG |

## 更新检测

官网下载配置的 macOS 对象，官网不同系统使用独立版本。

## Changelog

官网 macOSLog.js 的逐版公告、日期、更新项与小标题。

## 一键安装

通过官网公开下载接口为同一资产申请临时签名，再走签名 DMG 更新。

## 夜扫覆盖

VendorProbe、安装包扫描使用 `vendor:com.tencent.qq:stable` 和 `install:vendor:com.tencent.qq:stable`。日志由 ChangelogRecipeRegistry 枚举。

## 历史与实测

2026-12-07 对官网下载样本做了只读包检查，严格签名通过。分诊时生产检测无应答。

2026-12-07 在 Apple Silicon macOS 27.2（26B123）VM 用签名 Release CLI，官网测试副本从 `7.0.0` 原位升级至 `7.0.5`，`duo install` 返回 `installed` 和 `applied: true`。

复查官网 JS 时，`7.0.1` 的日期带时分秒，`6.9.20` 的说明使用编号而非短横线。规则读取这两种格式，VM 的日志夜扫达到 40 个版本的展示上限。下载签名服务的永久失败会在厂商源夜扫标出。
