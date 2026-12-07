# 钉钉

## 基本信息

- Bundle ID: `com.alibaba.DingTalkMac`
- Team ID: `XN6U3EV979`
- 观测版本: 9.0.10（60047162），官网正式版
- 发布渠道: 官网直装

## 覆盖矩阵

| 发行轨 | 检测 | 结构化日志 | 安装 |
| --- | --- | --- | --- |
| 官网正式版 | VendorProbe | 待取得官方版本日志 | 签名 PKG |

## 更新检测

官网 mac/d/ 的 GET 重定向。

## Changelog

官网黑板报为在线文档，待确认可按 macOS 版本取到的公开日志。

## 一键安装

官网 DMG 内含签名 PKG，走系统安装器路线。

## 夜扫覆盖

VendorProbe、安装包扫描使用 `vendor:com.alibaba.DingTalkMac:stable` 和 `install:vendor:com.alibaba.DingTalkMac:stable`。官网版本日志缺口保留。

## 历史与实测

2026-12-07 对官网下载样本做了只读包检查，严格签名通过。分诊时生产检测无应答。
