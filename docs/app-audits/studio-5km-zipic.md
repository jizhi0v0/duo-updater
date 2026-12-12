# Zipic

> 2026-12-12 · S · [官网](https://zipic.app/)正式版

## 分发与更新

[旧版 1.10.10](<https://releases.5km.tech/zipic/Zipic%201.10.10.dmg>) 与 [新版 1.10.11](<https://releases.5km.tech/zipic/Zipic%201.10.11.dmg>) 的 Bundle ID 均为 `studio.5km.zipic`，Team 均为 `SS9NT29VA7`。新版为 Universal，要求 macOS 13.0 或更高版本。[正式版 appcast](https://releases.5km.tech/zipic/appcast.xml) 中未见独立测试频道标签。

## 历史与实测

厂商 appcast 分别提供中英文更新说明。跟随实际选中的链接，保留功能、修复、改进与注意事项的分组。

Apple Silicon macOS 27.2 虚拟机中两个包都通过严格代码签名与 Gatekeeper 公证检查。

## Changelog

```text
    changelog pane  recipe changelog:studio.5km.zipic:-: 1 entries; newest 1.10.11: 7 items, headings ["✨ New Features", "🐛 Bug Fixes", "🚀 Other Improvements", "⚠️ Good to Know"]; first items ["One-Click Zipic Skill for AI Agents - Th", "CMYK Photos Keep Their Colors - Fixed PD", "Preset Hint No Longer Covers Tasks - Whe"]
```

## 一键安装

`channel-verify` 与 `duo check` 检测到正式版更新。执行 `duo install studio.5km.zipic --route sparkle --yes` 成功原位升级 1.10.10 (74) → 1.10.11 (75)。更新时核验了 Sparkle 归档签名。更新后严格代码签名检查通过，Team 未变，复检为最新。面板有 1 个版本，最新版有 7 条结构化说明。

## 夜扫覆盖

`sparkle:studio.5km.zipic:stable` 登记正式版 feed 与新版公钥。

`duo verify-install --full --only studio.5km.zipic` 首次核验通过，新版完整归档签名与登记公钥匹配。

`duo verify --changelog --only studio.5km.zipic` 通过，`changelog:studio.5km.zipic:-` 解析到 1 个版本。
