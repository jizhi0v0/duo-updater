# 钉钉

## 基本信息

- Bundle ID: `com.alibaba.DingTalkMac`
- Team ID: `XN6U3EV979`
- 观测版本: 9.0.10（60047162），官网正式版
- 发布渠道: 官网直装

## 覆盖矩阵

| 发行轨 | 检测 | 结构化日志 | 安装 |
| --- | --- | --- | --- |
| 官网正式版 | VendorProbe | ChangelogRecipe | 签名 PKG |

## 更新检测

[官网 Apple 芯片下载](https://www.dingtalk.com/mac/d/qd=mac-arm64)的 GET 重定向。

## Changelog

官网黑板报的公开索引按精确版本定位文档，再从正文提取明确支持 Mac 的功能分节与条目。索引可以先列出官网尚未分发的版本，例为当时的 9.0.15 和官网正式版 9.0.10。

## 一键安装

官网 arm64 DMG 内含已公证的签名 PKG，`Distribution` 声明 `hostArchitectures="arm64,x86_64"`，走系统安装器路线。Bom 的目标是 `/Applications/DingTalk.app`，厂商的 preinstall 会先删除该路径上的官网副本。只有这个固定位置的副本可交给系统安装器执行更新。

## 夜扫覆盖

VendorProbe、安装包扫描使用 `vendor:com.alibaba.DingTalkMac:stable` 和 `install:vendor:com.alibaba.DingTalkMac:stable`。日志由 ChangelogRecipeRegistry 枚举，使用本次探针返回的正式版本定位。

## 历史与实测

2026-12-07 对官网下载样本做了只读包检查，严格签名通过。分诊时生产检测无应答。

同一 9.0.10 发布提供 universal 与 arm64 官网镜像。VM 把 universal 镜像内的签名 PKG 交给系统安装器后，安装成功，但 `Tblive.app` 中多处签名密封资源被改写，`codesign --verify --deep --strict` 失败。改用 Apple 芯片专用镜像的已公证 PKG，系统安装器升级到 9.0.10，执行文件为 arm64，Team ID 为 `XN6U3EV979`，安装后整包通过严格签名校验。

最终签名 Release CLI 从 `9.0.5` 检出 `9.0.10`，下载 416,321,790 字节的官网 arm64 镜像，交接其中的签名 PKG。系统安装器执行交接的包后，整包通过 `codesign --verify --deep --strict`，复查报告已是最新。独立安装包夜扫拆开镜像并通过内层 PKG 的签名校验，读取到 Team ID `XN6U3EV979`。
