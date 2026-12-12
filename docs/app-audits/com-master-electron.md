# MasterGo

> 2026-12-12 · P · 官网 Apple 芯片版

## 分发与副本

[官方下载页](https://mastergo.com/resource)区分 Intel 和 Apple 芯片下载。后者使用 `electronMacM1` 对应的 `macos-arm/` 路径。Apple Silicon macOS 27.2 VM 核验 1.12.1 (1.12.1.221)、1.12.2 (1.12.2.238) 均为 arm64、`com.master.electron`、Team `9L83YS32C4`，严格签名与公证通过，最低系统 10.15。未见单独测试轨。未测试 Intel 包迁移。

## 更新检测与日志

- 两份 Apple 芯片包的 Electron 配置都指向 [macos 清单](https://static.mastergo.com/plugins/desktop/macos/latest-mac.yml)。[macos-arm 清单](https://static.mastergo.com/plugins/desktop/macos-arm/latest-mac.yml)公布同版本、不同大小与摘要的文件。Vendor 规则使用后者，要求短版本与 DMG 文件名一致，校验该 DMG 的 SHA-512，排除同清单的 ZIP 摘要。
- [官方更新记录](https://mastergo.com/updateRecord)按产品版本（例如 2.0.74）发布，无法与 Mac 客户端版本一一对应。保留网页入口，未提供结构化桌面版日志。

## 历史与实测

2026-12-12 在上述 VM 内，接入前 `channel-verify` 对 1.12.1 检出 1.12.2，选择 macos/ 下的 ZIP。
接入后同一旧包由 Vendor 检出 1.12.2，日志面板显示官方网页。

## 夜扫覆盖

同一 VM 上运行 `duo verify --only com.master.electron`，版本及已登记的日志空缺检查通过。`duo verify-install --only com.master.electron --full` 校验 Apple 芯片版 109,296,369 字节 DMG 通过。

## 一键安装

Developer ID 签名 CLI 在同一 VM 通过 `duo install com.master.electron --yes` 将未运行的 1.12.1 原位更新至 1.12.2。复检已是最新版，严格签名、Team 与公证均通过。未测运行中重启。
