# DisplayBuddy

> 2026-12-12 · S · [官网](https://displaybuddy.app/)正式版

## 分发与更新

[旧版 3.9.8](<https://displaybuddy.app/public/DisplayBuddy_3.9.8.dmg>) 与 [新版 3.9.9](<https://displaybuddy.app/public/DisplayBuddy_3.9.9.dmg>) 的 Bundle ID 均为 `com.sids.DisplayBuddy`，Team 均为 `2SL5ANA588`。新版为 Universal，要求 macOS 12.0 或更高版本。[正式版 appcast](https://displaybuddy.app/public/appcast.xml) 中未见独立测试频道标签。[1.45](https://displaybuddy.app/public/DisplayBuddy_1.45.dmg) 仍声明同一 feed 和公钥，Team 一致，检测目标同为 3.9.9。官网也列出 [Setapp 版本](https://setapp.com/apps/displaybuddy)，不以官网直装包代替订阅副本。

## 历史与实测

使用[官网历史](https://displaybuddy.app/release-notes)保留跨版本条目、日期及功能和修复小标题。2026-12-12 官网已列出 3.10.0，正式 appcast 的首条仍是 3.9.9。虚拟机另验[官网 3.10.0 安装包](https://displaybuddy.app/public/DisplayBuddy_3.10.0.dmg)，签名和公证通过，Bundle ID、Team、内置 feed 与公钥均和 3.9.9 一致。检测与一键更新跟随应用内 feed，日志中较新的条目不决定更新目标。

Apple Silicon macOS 27.2 虚拟机中两个包都通过严格代码签名与 Gatekeeper 公证检查。

## Changelog

```text
    changelog pane  recipe changelog:com.sids.DisplayBuddy:-: 24 entries; newest 3.10.0: 8 items, headings ["New Features", "Fixes and Improvements"]; first items ["Samsung Smart Monitors now support Direc", "LG Smart Monitors (webOS) can now change", "Samsung Smart Monitor setup can now find"]
```

## 一键安装

`channel-verify` 与 `duo check` 检测到正式版更新。执行 `duo install com.sids.DisplayBuddy --route sparkle --yes` 成功原位升级 3.9.8 (3.9.8) → 3.9.9 (3.9.9)。更新时核验了 Sparkle 归档签名。更新后严格代码签名检查通过，Team 未变，复检为最新。面板有 24 个版本，3.10.0 有 8 条结构化说明。

## 夜扫覆盖

`sparkle:com.sids.DisplayBuddy:stable` 登记正式版 feed 与新版公钥。

`duo verify-install --full --only com.sids.DisplayBuddy` 首次核验通过，新版完整归档签名与登记公钥匹配。

`duo verify --changelog --only com.sids.DisplayBuddy` 通过，`changelog:com.sids.DisplayBuddy:-` 解析到 24 个版本。
