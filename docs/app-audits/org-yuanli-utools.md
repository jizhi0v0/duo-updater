# uTools

> 2026-12-12 · P+C · 官网 Apple 芯片版

## 分发与副本

[官网下载页](https://www.u-tools.cn/download/)同时提供 Mac Intel 和 Apple 芯片下载。Homebrew `utools` cask 使用同一下载接口。8.0.1、8.0.2 的 arm64 DMG 均为 `org.yuanli.utools`，Team `9RRPKPTRUT`，最低系统 11.0。两份包的短版本和构建号均为对应的三段版本，严格签名和公证通过。官网未见独立测试轨。

## 更新检测与日志

- 两个正式版 DMG 均声明 Electron `latest-arm64`。[Apple 芯片更新清单](https://publish.u-tools.cn/release/latest-arm64-mac.yml)及 [Intel 清单](https://publish.u-tools.cn/release/latest-mac.yml)仍停在 7.8.0。Duo 使用优先级更高的 Vendor 规则，从官网读取以 `-arm64.dmg` 结尾的完整安装包，保留官网入口，由服务器生成临时 CDN 签名。
- [官方日志](https://www.u-tools.cn/changelog/)按版本、日期分段，8.0.2 是段落，8.0.0 有分类标题和列表。

## 夜扫覆盖

`duo verify --only org.yuanli.utools` 检查 `vendor:org.yuanli.utools:stable`、`changelog:org.yuanli.utools:stable` 及日志覆盖。`duo verify-install --full` 同一筛选条件检查完整 Apple 芯片 DMG，8.0.2 为 108,217,450 字节。以上均在 VM 通过。

## 历史与实测

2026-12-12 在 Apple Silicon macOS 27.2 VM 使用 `channel-verify` 检查官方 8.0.1、8.0.2 DMG，接入前两者均由 Electron 返回 7.8.0，遗漏 8.0.1 → 8.0.2。接入后 Vendor 对旧包检出 8.0.2，新包已是最新版。原生面板显示 38 个版本，最新 2 项，保留段落中的【新增】与【修复】。

## 一键安装

同一 VM 上，Developer ID 签名 CLI 通过 `duo install org.yuanli.utools --yes` 将未运行的 8.0.1 原位升级至 8.0.2。复检已是最新版，严格签名、Team 和公证均通过。该路径下载完整 DMG，未使用旧版 Electron ZIP。未验证运行中重启、插件或跨大版本升级。
