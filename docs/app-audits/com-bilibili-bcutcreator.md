# 必剪

> 2026-12-12 · P+C · 官网 Apple 芯片版

## 分发与副本

[官网](https://bcut.bilibili.cn/)提供 Apple 芯片与 Intel 两种 Mac 下载。[Homebrew bcut](https://github.com/Homebrew/homebrew-cask/blob/main/Casks/b/bcut.rb)按架构选择对应的包。3.11.23、3.11.24 官方 Apple 芯片 DMG 均含 arm64 的 `BCUT.app`，`com.bilibili.bcutcreator`，Team `746845GC96`，最低系统 10.14，严格签名和公证均通过。未见独立测试轨。未测试从 Intel 包迁移。

## 更新检测与日志

- [官网下载接口](https://member.bilibili.com/x/bcut/pc/upgrade/web?version=0&client_type=1)的 `client_type=1` 为 Mac。3.11.24 的 `package_download_url` 指向 Intel 构建 23369604，Apple 芯片下载按钮使用 `arm_pkg_url`（23369602）。Vendor 只取文件名短版本与 `data.version` 一致的 arm DMG。包内短版本与构建号均为三段版本，不比较 URL 中的数字构建号。响应未列出校验和。
- 同一响应的 `info` 仅有最新一个版本。日志面板按 HTML 换行拆开优化和修复两项，识别 JSON 转义的标签。

## 历史与实测

2026-12-12 在 Apple Silicon macOS 27.2 VM 上使用 `channel-verify` 检查上述两个 Apple 芯片包，接入前均无更新源。
接入后 3.11.23 检出 Vendor 3.11.24，日志面板一个版本、两项。

## 夜扫覆盖

同一 VM 以 `com.bilibili.bcutcreator` 筛选，`duo verify` 版本和日志各通过一项，`duo verify-install --full` 校验 132.1 MB Apple 芯片 DMG 通过。

## 一键安装

同一 VM 上，Developer ID 签名 CLI 通过 `duo install com.bilibili.bcutcreator --yes` 将未运行的 3.11.23 原位更新至 3.11.24，复检已是最新版。严格签名、Team 及 Gatekeeper 检查通过。未验证运行中重启。
