# Mole

> 2026-12-12 · S · [官网](https://mole.fit/)正式版

## 分发与更新

[旧版 1.23.0](<https://mole.fit/Mole-1.23.0.dmg>) 与 [新版 1.24.0](<https://mole.fit/Mole-1.24.0.dmg>) 的 Bundle ID 均为 `com.tw93.MoleApp`，Team 均为 `5EH69Y5X38`。新版为 Universal，要求 macOS 14.0 或更高版本。[正式版 appcast](https://mole.fit/appcast.xml) 中未见独立测试频道标签。

## 实测

Sparkle 提供多语言内嵌列表，1.24.0 的面板直接展示四条结构化更新。

Apple Silicon macOS 27.2 虚拟机中两个包都通过严格代码签名与 Gatekeeper 公证检查。

## 一键安装

`channel-verify` 与 `duo check` 检测到正式版更新。执行 `duo install com.tw93.MoleApp --route sparkle --yes` 成功原位升级 1.23.0 (421) → 1.24.0 (425)。更新时核验了 Sparkle 归档签名。更新后严格代码签名检查通过，Team 未变，复检为最新。面板有 3 个版本，最新版有 4 条结构化说明。

## 夜扫覆盖

`sparkle:com.tw93.MoleApp:stable` 登记正式版 feed 与新版公钥。

`duo verify-install --full --only com.tw93.MoleApp` 首次核验通过，新版完整归档签名与登记公钥匹配。
