# Apipost 8

> 2026-12-12 · P+C · 官网 Apple 芯片版

## 分发与副本

[官网下载页](https://www.apipost.cn/download.html)同时提供 Mac Intel 和 Apple 芯片下载。Homebrew `apipost` cask 使用同一下载接口。8.2.6、8.2.7 的 arm64 DMG 均为 `com.apipost.apipost.fe.desctop.cn.8.x`，Team `2TV49UR982`，最低系统 10.11。两份包的短版本和构建号均为对应的三段版本，严格签名和公证通过。检测面向该 ID 的官网版；大版本在标识里，所以下载和日志均限 8.x。官网未见公开测试轨。

官网另列经典版 7.2.6，说明与协作版 8 的项目数据不互通，切换需手动迁入。此处不跨版本线替换经典版。

## 更新检测与日志

- 官方 Apple 芯片按钮使用 `client=Mac&arch=arm64`，按 `version` 下载完整 DMG。每次点击重定向到临时签名的 CDN 地址，Duo 保留原始官网链接。两包有 Electron 辅助进程，未声明可用的 Sparkle 或 Electron 更新源。
- [官方日志](https://wiki.apipost.cn/docs/changelog)同时发布客户端及服务端更新。只读取带 8.x 版本的标题，保留日期和新增、优化、修复等分组，遇下一节即停止。

## 夜扫覆盖

`duo verify --only com.apipost.apipost.fe.desctop.cn.8.x` 检查 `vendor:com.apipost.apipost.fe.desctop.cn.8.x:stable`、`changelog:com.apipost.apipost.fe.desctop.cn.8.x:stable` 及日志覆盖。`duo verify-install --full` 同一筛选条件检查完整 Apple 芯片 DMG，8.2.7 为 125,072,715 字节。以上均在 VM 通过。

## 历史与实测

2026-12-12 在 Apple Silicon macOS 27.2 VM 使用 `channel-verify` 检查官方 8.2.6、8.2.7 DMG，接入前两者均为 unknown。接入后 Vendor 对旧包检出 8.2.7，新包已是最新版。原生面板显示 33 个版本，最新 17 项，保留新增、优化、修复三个标题。

## 一键安装

同一 VM 上，Developer ID 签名 CLI 通过 `duo install com.apipost.apipost.fe.desctop.cn.8.x --yes` 将未运行的 8.2.6 原位升级至 8.2.7。复检已是最新版，严格签名、Team 和公证均通过。仅验证 Apple 芯片版完整 DMG，未验证运行中重启、厂商更新器的增量或暂存行为。
