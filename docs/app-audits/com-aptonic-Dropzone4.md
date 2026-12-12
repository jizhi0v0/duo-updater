# Dropzone

> 2026-12-12 · S · [官网](https://aptonic.com/)正式版

## 分发与更新

[旧版 4.80.76](<https://updates.aptonic.com/dz4/Dropzone-4.80.76.zip>) 与 [新版 4.80.77](<https://updates.aptonic.com/dz4/Dropzone-4.80.77.zip>) 的 Bundle ID 均为 `com.aptonic.Dropzone4`，Team 均为 `WHS8PU6735`。新版为 Universal，要求 macOS 12.0 或更高版本。[正式版 appcast](https://updates.aptonic.com/dz4/updates.xml) 中未见独立测试频道标签。第 4 版历史 feed 中的 [4.80.8](https://updates.aptonic.com/dz4/Dropzone-4.80.8.zip) 等早期归档实测返回 404，无法用这些包确认更早的签名连续性。旧地址 https://aptonic.com/sparkle4/updates.xml 仍重定向到现行第 4 版源。

## 历史与实测

Dropzone 4 与 5 使用不同的 Bundle ID 和 feed，[大版本升级](https://aptonic.com/upgrade)单独授权。两组官网副本各自跟随 dz4 和 dz5 源。按标题和条目解析单次更新。

Apple Silicon macOS 27.2 虚拟机中第 4 版两个包都通过严格代码签名与 Gatekeeper 公证检查。

[5.1.9（3523）](https://updates.aptonic.com/dz5/Dropzone-5.1.9.zip) 和 [5.2.0（3546）](https://updates.aptonic.com/dz5/Dropzone-5.2.0.zip) 使用 `com.aptonic.Dropzone5` 和[第 5 版 feed](https://updates.aptonic.com/dz5/updates.xml)。两包的 Team 和公钥均与 4.80.77 一致，均通过严格签名及公证检查。Mac App Store 与 Setapp 版不使用这些直装包。

## Changelog

```text
    changelog pane  recipe changelog:com.aptonic.Dropzone4:-: 1 entries; newest 4.80.77: 1 items, headings []; first items ["Minor fixes"]
    changelog pane  recipe changelog:com.aptonic.Dropzone5:-: 1 entries; newest 5.2.0: 7 items, headings []; first items ["New: You can now switch grids by draggin", "New: Added per-grid controls in Settings", "New: Added Spanish localization"]
```

## 一键安装

`channel-verify` 与 `duo check` 检测到正式版更新。执行 `duo install com.aptonic.Dropzone4 --route sparkle --yes` 成功原位升级 4.80.76 (2867) → 4.80.77 (2871)。更新时核验了 Sparkle 归档签名。更新后严格代码签名检查通过，Team 未变，复检为最新。面板有 1 个版本，最新版有 1 条结构化说明。

第 5 版同样通过 `channel-verify` 和 `duo check` 检测到更新，`duo install com.aptonic.Dropzone5 --route sparkle --yes` 通过归档签名核验，成功原位升级 5.1.9 (3523) → 5.2.0 (3546)。更新后严格代码签名检查通过，Team 未变，复检为最新。面板有 1 个版本，最新版有 7 条结构化说明。

## 夜扫覆盖

`sparkle:com.aptonic.Dropzone4:stable` 登记正式版 feed 与新版公钥。

`duo verify-install --full --only com.aptonic.Dropzone4` 首次核验通过，新版完整归档签名与登记公钥匹配。

`duo verify --changelog --only com.aptonic.Dropzone4` 通过，`changelog:com.aptonic.Dropzone4:-` 解析到 1 个版本。

第 5 版单独登记 `sparkle:com.aptonic.Dropzone5:stable`，`duo verify-install --full --only com.aptonic.Dropzone5` 首次核验完整归档签名通过。`duo verify --changelog --only com.aptonic.Dropzone5` 通过，`changelog:com.aptonic.Dropzone5:-` 解析到 1 个版本。
