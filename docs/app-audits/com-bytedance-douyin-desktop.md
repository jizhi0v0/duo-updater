# 抖音

## 基本信息

- Bundle ID: `com.bytedance.douyin.desktop`
- Team ID: `JH23ZR9LF5`
- 观测版本: 8.8.0（014320），官网正式版
- 发布渠道: 官网直装

## 覆盖矩阵

| 发行轨 | 检测 | 结构化日志 | 安装 |
| --- | --- | --- | --- |
| 官网正式版 | VendorProbe | 待取得官方版本日志 | 厂商签名 DMG |

## 更新检测

官网下载页当前 Mac 按钮。页面的序列化数据还包含旧版和其他平台。

## Changelog

官网下载页发布安装包和版本，尚未找到随官网正式版发布的逐版日志。

## 一键安装

官网 universal DMG。

## 夜扫覆盖

VendorProbe、安装包扫描使用 `vendor:com.bytedance.douyin.desktop:stable` 和 `install:vendor:com.bytedance.douyin.desktop:stable`。官网版本日志缺口保留。

## 历史与实测

2026-12-07 对官网下载样本做了只读包检查，严格签名通过。分诊时生产检测无应答。

2026-12-07 在 Apple Silicon macOS 27.2（26B123）VM 用签名 Release CLI，官网测试副本从 `8.7.0` 原位升级至 `8.8.0`，`duo install` 返回 `installed` 和 `applied: true`。
