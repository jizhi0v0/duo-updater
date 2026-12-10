# FineTune

## 覆盖

| 副本 | 检测 | 一键安装 | 结构化日志 |
|---|---|---|---|
| 官网 1.1.0 起，`com.finetuneapp.FineTune` | 读取包内 Sparkle appcast，比较 build 并按 macOS 下限选版本 | 官方 DMG，校验 Ed25519、Developer ID、Team ID 和 bundle ID | 从官方 GitHub Releases 读取版本及日期，保留分节标题 |
| 官网 1.0（GitHub 标签 v1.0.0） | 初始发行未内置 Sparkle，使用同一官方 appcast 的补全项 | 现有无公钥 Sparkle 路径校验 DMG 内应用的 Developer ID、Team ID 和 bundle ID | 同一官方发布列表 |
| Homebrew `finetune` | cask 为 `auto_updates true`，分发同一官方 DMG | 沿用 Brew 托管安装策略 | 同一官方发布列表 |

厂商以 GitHub 正式版发行，当前 appcast 无测试轨标签、独立测试 feed 或增量包。可见的 13 个 GitHub 发布均标记为正式版。商店里同名的 Flavio Tordini 应用使用另一个 bundle ID。包内 appcast 当前最新的 1.8.0 和 1.9.0 需要 macOS 15.4。macOS 15.0–15.3 仍可使用该 appcast 的 1.7.0 完整 DMG。

[官方发布列表](https://github.com/ronitsingh10/FineTune/releases) · [官网 appcast](https://raw.githubusercontent.com/ronitsingh10/FineTune/main/appcast.xml) · [发行流程](https://github.com/ronitsingh10/FineTune/blob/main/.github/workflows/release.yml) · [Homebrew cask](https://formulae.brew.sh/cask/finetune)

## 历史与实测

2026-12-10 抽查官网 1.0/1、1.1.0/21、1.2.0/23、1.4.1/33、1.7.0/36、1.8.0/37、1.9.0/38。七个 DMG 内的 app 都含 arm64 和 x86_64，bundle ID 及 Team `MA94NC8B2C` 一致，严格签名和 Gatekeeper 公证检查通过。1.0 未声明更新 feed 或公钥。后续样本使用同一 appcast 和公钥。

Apple Silicon macOS 上，接入后的 `channel-verify` 将挂载的五份官方 DMG 判为 stable。1.0 经补全 feed，1.1.0、1.7.0 和 1.8.0 经包内 feed，均检测到 1.9.0。1.9.0 已是最新。五份实包均显示十版结构化日志，1.9.0 包含七项说明，保留功能、设备图标和修复标题。日志也保留 1.3.0 发布记录中关于自更新器的手动下载提示。另用包内公钥验证了 1.7.0、1.8.0、1.9.0 完整 DMG 的 Ed25519 签名。2026-12-10 在 Apple Silicon macOS 27.2 VM，官网 1.8.0、1.3.0 和缺少 feed 的 1.0 均原地升级到 1.9.0。1.8.0 运行中升级后经 Duo 重启，PID 改变，十秒后包版本仍为 1.9.0。更新后报告已是最新，严格签名、公证和 Team ID 复验通过。

## 夜扫覆盖

`sparkle:com.finetuneapp.FineTune:stable` 检查官网正式版 appcast 和签名 DMG。`sparkle:com.finetuneapp.FineTune:stable:legacy-no-key` 检查旧副本的补全路径和 DMG 身份。通过 `feed:com.finetuneapp.finetune` 监控补全地址，并通过 `changelog:com.finetuneapp.FineTune:-` 检查发布页。2026-12-10 定向实跑，两条完整安装包检查、补全 feed 和结构化日志检查均通过。
