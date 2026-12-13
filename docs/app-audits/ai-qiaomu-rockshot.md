# Rockshot

## Installed copies

The direct app uses `ai.qiaomu.rockshot`.

Versions 2.3.0 (250), 2.9.10 (273) and 2.9.11 (274) share an ID, Team and embedded
[GitHub appcast](https://github.com/joeseesun/rockshot/releases/latest/download/appcast.xml).
Version 2.9.12 (275) switched to the [website mirror](https://rockshot.qiaomu.ai/appcast.xml)
with the same EdDSA key. Both live feeds were byte-identical on 2026-12-14.
All four require macOS 13.0. The early binary was arm64. Recent builds are Universal.
Duo reads each bundle’s own feed. The 26 releases examined used stable Mac versions.
The changelog excludes separate Windows and Linux tags.

The native release text began with `<style>:root` in `channel-verify`.
The [GitHub release notes](https://github.com/joeseesun/rockshot/releases/tag/v2.9.12)
provide the actual changes. The changelog skips checksum and installation sections.

## Installation and monitoring

The 2.9.10 `Autoupdate` binary includes `BinaryDelta` and `bspatch`.
The 2.9.12 appcast offers the 97,168,784-byte full DMG and a 24,494,050-byte patch from
build 274. Duo selects the public update and eligible patch through Sparkle without
using its local cache. Nightly checks verify the full archive with the installed key
from both feed groups.

| Nightly check | Source |
|---|---|
| `install:sparkle:ai.qiaomu.rockshot:stable` | Website feed in 2.9.12 |
| `install:sparkle:ai.qiaomu.rockshot:stable:legacy-feed` | GitHub feed in earlier releases |
| `changelog:ai.qiaomu.rockshot:stable` | GitHub release history |

## 历史与实测

Checked the [official releases](https://github.com/joeseesun/rockshot/releases) on 2026-12-13 and 2026-12-14.
Both 2.9.11 and 2.9.12 passed strict code signing and notarization checks with Team `BRCU3DPFH4`.
The [2.9.12 disk image](https://github.com/joeseesun/rockshot/releases/download/v2.9.12/Rockshot-v2.9.12.dmg) matched
the published SHA-256 digest `83a921bd41b723b8d0f05be21b4a81e7600448f0acb6ca0840cef01a54a2cc99`.

## Changelog

On the original 2.9.11 DMG, `channel-verify --expect stable` selected 2.9.12. The 2.9.10 app also selected 2.9.12, and the 2.9.12 bundle reported up to date on its new feed.

```text
changelog pane  recipe changelog:ai.qiaomu.rockshot:stable: 26 entries; newest 2.9.12: 3 items, headings []; first items ["**全新品牌主图标与 5 套可解锁应用图标体系**：主图标焕新为「暗夜摇滚」，在", "**应用内更新源直连加速与失败引导**：Sparkle 更新源升级至官网直连镜像", "**录屏悬浮工具栏与 GIF 导出提速**：录屏工具栏改为非抢焦点面板，GIF "]
```

## VM upgrades

The signed Release CLI updated 2.9.11 (274) → 2.9.12 (275) in an Apple Silicon macOS 27.2 VM on 2026-12-14.
The closed copy stayed closed, and `duo check` changed from update available to up to date.
The second run began with the original release running. `duo restart` replaced the process.
The new version stayed running for ten seconds. Both installs changed the inode, saved a backup
and passed strict code signing and notarization checks. No new installer appeared in the
inspected cache or application support folders during the running test.
Each upgrade downloaded 121,662,834 bytes.

The 274 → 275 transfer included both the patch and full image. VM logs for this upgrade recorded
a source hash mismatch while applying the patch followed by a successful full archive retry.
A separate 273 → 275 test needed only the 97,168,784-byte DMG. The original 2.9.10
disk image had a stapled ticket, and the nested app relied on Gatekeeper to resolve its
notarization. The original DMG and its mounted app were assessed separately before installation.
