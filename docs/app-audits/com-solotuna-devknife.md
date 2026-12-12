# DevKnife

> 2026-12-12 · S · [官网](https://devknife.app/)正式版

## 分发与更新

[旧版 1.19.0](<https://files.solotuna.com/devknife/DevKnife-1.19.0.dmg>) 与 [新版 1.20.0](<https://files.solotuna.com/devknife/DevKnife-1.20.0.dmg>) 的 Bundle ID 均为 `com.solotuna.devknife`，Team 均为 `RTL2SHG8YB`。新版为 arm64，要求 macOS 14.0 或更高版本。[正式版 appcast](https://files.solotuna.com/devknife/appcast.xml) 中未见独立测试频道标签。[Mac App Store 版](https://apps.apple.com/us/app/devknife/id6747738193) 受沙盒限制，功能与直装版有别，商店收据副本仍交由商店更新。

## 历史与实测

跟随厂商 appcast 所选的版本页面，按二级标题中的版本和日期分组，保留历史条目。

Apple Silicon macOS 27.2 虚拟机中两个包都通过严格代码签名与 Gatekeeper 公证检查。

## Changelog

```text
    changelog pane  recipe changelog:com.solotuna.devknife:-: 3 entries; newest 1.20.0: 5 items, headings []; first items ["Added a new Website Audit tool for findi", "Added bulk domain availability checks to", "Added email-based crash reporting to the"]
```

## 一键安装

`channel-verify` 与 `duo check` 检测到正式版更新。执行 `duo install com.solotuna.devknife --route sparkle --yes` 成功原位升级 1.19.0 (41) → 1.20.0 (43)。更新时核验了 Sparkle 归档签名。更新后严格代码签名检查通过，Team 未变，复检为最新。面板有 3 个版本，最新版有 5 条结构化说明。

## 夜扫覆盖

`sparkle:com.solotuna.devknife:stable` 登记正式版 feed 与新版公钥。

`duo verify-install --full --only com.solotuna.devknife` 首次核验通过，新版完整归档签名与登记公钥匹配。

`duo verify --changelog --only com.solotuna.devknife` 通过，`changelog:com.solotuna.devknife:-` 解析到 3 个版本。
