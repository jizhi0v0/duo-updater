# Recordly

## 覆盖

官网直装包的 bundle ID 为 `dev.recordly.app`。Electron 配置使用 GitHub provider，早期包内的 `webadderall/Recordly` 已迁移到 `webadderallorg/Recordly`。Duo 使用当前仓库。正式轨只取数字版本的正式发布。实验轨按版本比较正式及 Beta 发布，允许等待 Beta 晋升为更新的正式版本。

1.4.0-beta.1 起，厂商在 Electron 的 `Recordly/app-settings.json` 中保存 `experimentalUpdatesEnabled`。只有有效 UTF-8 JSON 中字面量 `true` 才启用实验轨。较早版本和未启用的副本查正式轨，装着较新的实验版时不会降级。两个轨道都选择 `Recordly-arm64.dmg`，校验 GitHub 为该资产提供的 SHA-256、签名、Team ID、bundle ID 和所报版本。Intel-only 包、ZIP、blockmap 和测试资产不进入该路径。带 Mac App Store 收据的副本仍由商店更新。

## 更新日志

两个轨道直接复用 GitHub Release 的 Markdown 正文。1.4.0 列出 Features 与 Bug fixes，2.0.0-beta.3 列出该实验版的 Diff。

## 历史与实测

2026-12-05 检查了官方 arm64 1.3.3、1.4.0 和 2.0.0-beta.3。三个包的短版本和构建版本均对应发布版本，Team 为 `54QUWA9PZA`，严格签名和 Gatekeeper 公证检查通过。旧版 Duo 在 VM 中检查 1.3.3 时没有应答源。

## 夜扫覆盖

`duo verify` 和 `duo verify-install` 从 GitHub 注册表枚举 `github:webadderallorg/Recordly:stable` 和 `github:webadderallorg/Recordly:beta`。两个检查目标均使用官网 ARM64 DMG。GitHub 正文和版本来自同一发布条目。

[官方发布](https://github.com/webadderallorg/Recordly/releases) · [厂商实验轨配置](https://github.com/webadderallorg/Recordly/blob/v1.4.0/electron/updateChannel.ts)
