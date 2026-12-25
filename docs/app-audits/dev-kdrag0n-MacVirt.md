# OrbStack

> 审计日期 2026-06-04 · 模式 REPORT（已接入）· 结论：**stable/beta/canary 三 channel 全覆盖（检测+一键+ChannelBinding+Changelog）**

## 基本信息
- Bundle ID: `dev.kdrag0n.MacVirt`（三 channel **共用**同一 bundle id）
- 自更新机制: Sparkle appcast（`appcast.new.xml`，Info.plist 无 `SUFeedURL`，手动保存）
- Team ID: `HUAQ24HBR6`（无 SUPublicEDKey，一键走 codesign path）

## 覆盖矩阵

> ✓ = 已接入  ○ = 可接入(未实现)  ✗ = 已调查不可行  — = 不适用

|              | Sparkle | Homebrew | MAS | GitHub | VendorProbe |
|--------------|---------|----------|-----|--------|-------------|
| **stable**   | ✗(无SUFeedURL) | ✗(auto) | — | — | ✓ |
| **beta**     | ✗(无SUFeedURL) | —       | — | — | ✓ |
| **canary**   | ✗(无SUFeedURL) | —       | — | — | ✓ |

当前生效源: **VendorProbe**（三 channel 均命中，appcast URL 相同，regex 各自锚定 `<sparkle:channel>` 标签）

## Channel 详情（Pattern C — 共享 bundle id，channel-tag）

| Channel | Bundle ID | 独立/共享 | 检测信号 | 门控方式 | 状态 |
|---------|-----------|----------|---------|---------|------|
| stable  | `dev.kdrag0n.MacVirt` | 共享 | `OrbStackChannel` 读 `updates_optinChannel` pref | `<sparkle:channel>stable</sparkle:channel>` | ✓ |
| beta    | `dev.kdrag0n.MacVirt` | 共享 | 同上 → `.beta` | `<sparkle:channel>beta</sparkle:channel>` | ✓ |
| canary  | `dev.kdrag0n.MacVirt` | 共享 | 同上 → `.canary` | `<sparkle:channel>canary</sparkle:channel>` | ✓ |

`OrbStackChannel.resolveCurrent()` 读 `UserDefaults[updates_optinChannel]`（String `"stable"`/`"beta"`/`"canary"`），unreadable 时回落到 `.stable`。ChannelBinding 只设 `channel`，不设 `feedOverride`（appcast 固定不变；VendorProbeRecipe 已写死 URL + channel）。

## 更新检测
- 端点: `https://cdn-updates.orbstack.dev/arm64/appcast.new.xml`（三 channel 共用）
- 在同一个 `<item>` 内查找目标频道和完整 arm64 DMG，允许频道标签位于下载地址前后。版本和安装地址都取自该 DMG，跳过增量包。
- 从文件名读取营销版本和构建号。先比较营销版本，版本相同时再比较 `CFBundleVersion`。安装前核对签名包中的两个版本字段。
- 旧 appcast.xml 冻结于 2.1.2，已弃用，勿混用

## Changelog
- ChangelogRecipe ✓（`docs.orbstack.dev/release-notes`）
- 无 channel 分支（stable/beta/canary 共用同一 release notes 页）

## 一键安装
- ✓ 三 channel 均支持（dmg，从同一 appcast 对应 channel 块提取 `<enclosure url>`）
- Team HUAQ24HBR6 门控

## channel-verify 状态
- ✓ **stable 已验证 2026-06-04**（`--scan` 跑生产 `AppScanner`→`ChannelBinding`）。`updates_optinChannel` 未设时判定为 **stable**；VendorProbe 应答 2.1.3=installed。**beta/canary 也已在真实 bundle 上验证**（`updates_optinChannel`=beta/canary 时 `--scan` 结果相应为 beta/canary；验证用的临时改动已还原）→ 三 channel 全部验证 ✓。证据见下文「如何复验」。

## 如何复验

`channel-verify` 对**真实 bundle** 跑生产 `ReleaseChannel.detect()` + `VendorProbeSource`（不是重实现）。原始验证 2026-06-04。

```
swift run --package-path application-test channel-verify --scan dev.kdrag0n.MacVirt --expect stable
```

## 历史与实测

2026-12-25 复测 `appcast.new.xml`，stable、beta、canary 的 2.3.0 条目均先列出 `OrbStack_v2.3.0_25366_arm64.dmg` 和增量包，再写频道标签。旧版 2.2.5 的频道标签在前。原规则会漏掉 canary，并给 stable 和 beta 返回旧版本。调整后，三个频道都解析到 2.3.0 的完整安装包。

同日复测发现，单看 2.3.0 会漏报从构建号 25365 到 25366 的更新。三个频道的完整包文件名都包含 25366，更新检测按所选频道读取构建号。只读挂载官方 arm64 完整包，确认 `dev.kdrag0n.MacVirt` 的 `CFBundleShortVersionString` 为 2.3.0、`CFBundleVersion` 为 25366，且通过 Apple generic 和 Team ID `HUAQ24HBR6` 的严格签名校验。

从 recipe 注释迁出（2026-09-14）。正文逐字，只去掉了行首 `// `；每组标明出处。

### Recipes/dev-kdrag0n-MacVirt.swift — VendorProbe（一份 appcast 装所有 channel）

转引自 recipe 注释，未复测。整段原文；代码里只把旧 `appcast.xml` 冻结时的版本号 2.1.2 换成了「an older release」。原句没写日期，引入它的提交是 `44ccb054`（2026-06-03）。

OrbStack — one Sparkle appcast (`appcast.new.xml`; the old `appcast.xml`
froze at 2.1.2) carrying every channel as <sparkle:channel> elements.
OrbStack has no Info.plist SUFeedURL, so it reaches us here, not via
SparkleAppcastSource; `AppScanner` reads `updates_optinChannel` to set
the install's channel (see `OrbStackChannel`) and we pick the matching
recipe per `channel`. Each anchors its regex to its own channel tag, so
a user is only ever offered their channel's build. Install stays on the
codesign path (Team HUAQ24HBR6) — OrbStack ships no SUPublicEDKey.

### Recipes/dev-kdrag0n-MacVirt.swift — `channelProofs`（同一个 dmg 在各 channel 间晋升）

转引自 recipe 注释，未复测。整段原文；代码里留下的是结论（同一个 dmg 在各 channel 间晋升，所以证据是 channel 标签锚），2026-08-09 三条 channel 同为 `v2.2.3_20963` 这个例子搬到这里。

OrbStack publishes one appcast with a `<sparkle:channel>` tag per item and
promotes the same dmg across channels (all three were v2.2.3_20963 on
2026-08-09). The channel tag the patterns are anchored to is the proof.
Both halves named, like WeChat RC and for the same reason: one appcast
serves all three channels, and the `<sparkle:channel>` prefix on the
version pattern and on the install pattern is what confines each to its
own `<item>`. Losing it from the install pattern alone would let the
enclosure match the first item in the feed regardless of channel.
