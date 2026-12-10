# AgentsView

## 基本信息
- Bundle ID: `io.agentsview.desktop`
- Team ID 为 `2YMZH84KR8`（William McKinney），自 0.51.0 起为 `F5VF635APT`（Kenn Software Inc.）。
- 观测版本为 0.41.1、0.50.0、0.51.0。
- 内置 Tauri 自更新器使用 [GitHub updater feed](https://github.com/kenn-io/agentsview/releases/download/updater/latest.json) 和内置 minisign 公钥。DuoUpdater 通过 GitHub Releases 检测和下载。
- 分发: GitHub Releases (`kenn-io/agentsview`) / Homebrew cask `agentsview`

## 覆盖矩阵

> ✓ = 已接入  ○ = 可接入(未实现)  ✗ = 已调查不可行  — = 不适用

|            | Sparkle | Homebrew | MAS | GitHub | VendorProbe |
|------------|---------|----------|-----|--------|-------------|
| **stable** | —       | —        | —   | ✓      | —           |

当前生效源（`UpdateChecker` 优先链中第一个应答的）: **GitHub**。

## Channel 详情

| Channel | Bundle ID | 独立/共享 | 检测信号 | 门控方式 | 状态 |
|---------|-----------|----------|---------|---------|------|
| stable  | `io.agentsview.desktop` | 单一渠道 | — | tag 锚 `^vX.Y.Z$` | ✓ |

单渠道。最近 40 个 release 全部非 prerelease；稳定 tag `vX.Y.Z`。

## 更新检测
- 源: `kenn-io/agentsview` GitHub Releases，`/releases/latest`
- 版本方案: tag `v0.41.1` → `0.41.1` == 包的 short 与 build。同构，无陷阱。

## 增量更新（delta / binary patch）

| | 客户端能力 | 服务端实际下发 | 我们能否消费 |
|---|---|---|---|
| 结论 | 没查 | 无 | 不能 |
| 证据 | — | release 资产只有 dmg/AppImage/tar.gz/msi，无 delta（观测 2026-08-30） | — |

## Changelog
- 来源: GitHub Release body（`GitHubReleasesSource` 原生带回）
- 跟随 channel: 是，仅 stable
- Recipe 状态: 不需要

## 一键安装
- 状态: **支持**
- 格式: dmg — `AgentsView_{v}_aarch64.dmg`（arm64-only；`_x64.dmg` 是 Intel 孪生）
- Pattern: `^AgentsView_[0-9.]+_aarch64\.dmg$`, kind `.dmg`
- **读的是**: 人人可手动下载的 GA（官方 repo 公开资产）
- 包验（2026-08-30，v0.41.1 挂载）: `io.agentsview.desktop` / `0.41.1`，
  `Developer ID Application: William McKinney (2YMZH84KR8)`，notarized
- **已知缺口**：最近 40 个 release 里 **2 个（v0.41.0、v0.33.1）没发 mac dmg**，
  只有 tar.gz。`GitHubReleasesSource` 的 release walk 会跳过这类条目、一键落在
  最近一个有 dmg 的 release 上（检测仍对最新 tag）——与 cask livecheck 的语义一致。

## 签名迁移（2026-12-10）

[0.50.0](https://github.com/kenn-io/agentsview/releases/tag/v0.50.0) 和
[0.51.0](https://github.com/kenn-io/agentsview/releases/tag/v0.51.0) 的 arm64 DMG
均与 GitHub 发布记录的 SHA-256 一致。两版应用的 plist 和签名标识均为
`io.agentsview.desktop`，严格验签通过，Gatekeeper 返回 `Notarized Developer ID`。
夜扫从 0.44.0 到 0.50.0 记录了旧 Team，初次接入时检查的 0.41.1 也使用旧 Team。

旧版 macOS 指定要求只接受 `2YMZH84KR8`。从已验签的 0.50.0 二进制确认其内置的
minisign 公钥与 [0.50.0 源码](https://github.com/kenn-io/agentsview/blob/v0.50.0/desktop/src-tauri/tauri.conf.json)
一致。用该公钥验证 0.51.0 的 Tauri 自更新归档签名通过，归档内应用和 0.51.0 DMG 内应用
严格验签通过且 CDHash 均为 `bb49ad5de2415effa1faa333457b37410291b708`。
[厂商的公证记录](https://github.com/kenn-io/agentsview/releases/download/v0.51.0/AgentsView_0.51.0_aarch64.dmg.macos-notarization.json)
也将该 DMG 的 SHA-256 与新 Team 关联。

DuoUpdater 仅对该 signed bundle ID 接受旧 Team 到新 Team 的迁移，并按 Apple
Developer ID Application 要求验证两份应用各自的证书链。特权替换使用新 Team 的要求和
已验证的下载包 CDHash 复验暂存副本。新 Team 签名的已安装副本继续按其指定要求更新。
从新 Team 回滚到旧 Team 会被现有回滚验签拒绝。

## 已知问题
- 见上：偶发无 mac 资产的 release 由 release walk 兜住（上限
  `maxReleasesWithoutMacOSAsset` 防 pattern 失效静默化）。

## 如何复验
```
# GET https://api.github.com/repos/kenn-io/agentsview/releases/latest → v0.41.1
# 挂载 AgentsView_0.41.1_aarch64.dmg → io.agentsview.desktop / 0.41.1
# channel-verify --check io.agentsview.desktop → winning=GitHub, up to date
```

## 建议下一步
无。检测 + 一键 + changelog 均已覆盖。

## 历史与实测

从 recipe 注释迁出（2026-09-14）。正文逐字，只去掉了行首 `// `；每组标明出处。

### Recipes/io-agentsview-desktop.swift — GitHubReleaseRule（没有 mac dmg 的发布）

转引自 recipe 注释，未复测。整段原文；代码里把「Two of the last forty releases shipped」改成了「Some releases ship」，两个具体版本留在代码里。原句没写日期，引入它的提交是 `a1579897`（2026-08-30）。

AgentsView — browser for past AI coding sessions, no SUFeedURL,
GitHub v-tags. Two of the last forty releases shipped no mac dmg at
all (v0.41.0 and v0.33.1 were tar.gz-only) — the release walk skips
them and one-click lands on the newest dmg-bearing release, same
semantics the cask livecheck encodes. The aarch64 dmg is arm64-only
(AgentsView_{v}_x64.dmg is the Intel twin); Team 2YMZH84KR8,
notarized. Mounted v0.41.1: io.agentsview.desktop, short == build.
