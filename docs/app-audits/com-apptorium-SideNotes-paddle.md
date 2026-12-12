# SideNotes

> 2026-12-12 · S · [官网](https://www.apptorium.com/sidenotes)正式版

## 分发与更新

[旧版 1.6.5](<https://www.apptorium.com/public/products/sidenotes/releases/SideNotes-1.6.5.zip>) 与 [新版 1.6.6](<https://www.apptorium.com/public/products/sidenotes/releases/SideNotes-1.6.6.zip>) 的 Bundle ID 均为 `com.apptorium.SideNotes-paddle`，Team 均为 `MLZTD8K9AU`。新版为 Universal，要求 macOS 13 或更高版本。[正式版 appcast](https://www.apptorium.com/updates/sidenotes) 中未见独立测试频道标签。本次只覆盖 Paddle 直装包，另有 [Mac App Store 版](https://apps.apple.com/us/app/sidenotes/id1441958036)。

## 历史与实测

官网历史卡片只列摘要。直接使用 appcast 中的详细列表并保留小标题，不把摘要和阅读全文链接计入条目。

Apple Silicon macOS 27.2 虚拟机中两个包都通过严格代码签名与 Gatekeeper 公证检查。

## Changelog

```text
    changelog pane  recipe changelog:com.apptorium.SideNotes-paddle:-: 1 entries; newest 1.6.6: 1 items, headings ["Bug Fixes"]; first items ["Fixed an issue that could make SideNotes"]
```

## 一键安装

`channel-verify` 与 `duo check` 检测到正式版更新。执行 `duo install com.apptorium.SideNotes-paddle --route sparkle --yes` 成功原位升级 1.6.5 (705) → 1.6.6 (713)。安装时依赖代码签名与 Team 校验。更新后严格代码签名检查通过，Team 未变，复检为最新。面板有 1 个版本，最新版有 1 条结构化说明。

## 夜扫覆盖

`sparkle:com.apptorium.SideNotes-paddle:stable` 登记正式版 feed。包内没有 SUPublicEDKey，夜扫仅核验安装包身份，不能证明 EdDSA 签名连续性。

`duo verify-install --full --only com.apptorium.SideNotes-paddle` 首次核验通过，核对了 Bundle ID 和签名 Team。

`duo verify --changelog --only com.apptorium.SideNotes-paddle` 通过，`changelog:com.apptorium.SideNotes-paddle:-` 解析到 1 个版本。
