# Quiet

## 基本信息

- Bundle ID `com.s1dashu.quietmd`，Developer ID Team `9UXM7M6CX5`，包内最低系统 macOS 13。
- 直装来自官网或 GitHub Releases。0.1.0–0.1.3 要手动更新。0.1.4 起读取官网的 macOS 更新清单，经 minisign 校验后更新。公开 GitHub Releases 只有稳定轨。
- 0.2.1 的 DMG 内是 `Quiet.app`，ZIP 内保留 `quiet.md.app` 路径以兼容旧更新程序。两个名称共用 bundle ID，Duo 在原安装路径替换。
- 上游仓库提供一个声明 `auto_updates true` 的 cask。Homebrew 官方目录暂无此 cask，本次未确认可安装它的公开 tap。有实际 tap 安装收据的副本优先走 Duo 的 Homebrew 所有权规则。

[发行历史](https://github.com/s1dashu/quiet-md/releases) · [0.1.4 发行说明](https://github.com/s1dashu/quiet-md/releases/tag/v0.1.4) · [官网清单](https://download.quiet.md/latest/update-macos-arm64.json) · [上游 cask](https://github.com/s1dashu/quiet-md/blob/v0.2.1/packaging/homebrew/quietmd.rb)

## 覆盖

| 能力 | 稳定版直装 |
| --- | --- |
| 检测 | GitHub Releases，匹配正式版 `vX.Y.Z` 一类的纯数字 tag，拒绝后缀和标记为预发行的 release。 |
| Changelog | 解析同仓库的版本说明。双语说明保留中文段，跳过英文副本、下载清单及 CI 验证说明。 |
| 一键安装 | 选择 Apple Silicon ZIP，沿用 Developer ID、bundle ID 和签名 Team 校验，原地升级。 |
| 夜扫 | GitHub 规则的 ID 为 `github:s1dashu/quiet-md:stable`。检测、日志和安装资产都由相应的现有枚举器收录。 |

## 历史与实测

- 2026-12-01，arm64 macOS 27.2。检查 0.1.0、0.1.13、0.1.14、0.2.0、0.2.1 的 GitHub ZIP，均为同一 bundle ID 和 Team，marketing 与 build 相等。0.2.0 ZIP 和 0.2.1 ZIP、DMG 三份应用通过严格签名校验并被 Gatekeeper 判为已公证。
- Quiet 自带的 0.2.0 → 0.2.1 更新实际保留 `quiet.md.app` 路径，原 `quiet` 链接、测试笔记仍可用。0.2.0 源码的替换目标同样是原路径。新版 DMG 的应用名是 `Quiet.app`。

[0.2.0 更新实现](https://github.com/s1dashu/quiet-md/blob/v0.2.0/src/update.rs) · [0.2.1 发行说明](https://github.com/s1dashu/quiet-md/releases/tag/v0.2.1)
