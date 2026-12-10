# LobsterAI

Bundle ID `com.lobsterai.app`，Developer ID Team `HUW3H8NBU9`。官网 [LobsterAI](https://lobsterai.youdao.com/) 与 [GitHub Releases](https://github.com/netease-youdao/LobsterAI/releases) 提供稳定版。标签从带 `v` 的语义版本过渡到日历版本，两种格式用同一规则。新包声明 GitHub 的 Electron 更新配置，发布资产以 arm64 DMG 为主，Duo 通过显式 GitHub 规则读取版本、安装包及发布说明。Intel DMG 为同一产品的单独架构，Duo 选择 Apple Silicon 安装包。

## 夜扫覆盖

`github:netease-youdao/LobsterAI:stable` 枚举版本源，`install:github:netease-youdao/LobsterAI:stable` 验证完整 arm64 DMG。

## 历史与实测

2026-12-10 检查 0.1.16、2026.11.30、2026.12.3 的官方包，标识和 Team 一致。0.1.16 无 `app-update.yml`，仍可用同一 GitHub 规则。

Apple Silicon macOS 27.2 VM 从 2026.11.30 通过 GitHub arm64 DMG 原地更新到 2026.12.3。
