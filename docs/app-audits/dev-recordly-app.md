# Recordly

## 覆盖

官网直装包的 bundle ID 为 `dev.recordly.app`。Electron 配置使用 GitHub provider，早期包内的 `webadderall/Recordly` 已迁移到 `webadderallorg/Recordly`。Duo 使用当前仓库。正式轨只取数字版本的正式发布。实验轨按版本比较正式及 Beta 发布，允许等待 Beta 晋升为更新的正式版本。

1.4.0-beta.1 起，厂商在 Electron 的 `Recordly/app-settings.json` 中保存 `experimentalUpdatesEnabled`。只有有效 UTF-8 JSON 中字面量 `true` 才启用实验轨。较早版本和未启用的副本查正式轨，装着较新的实验版时不会降级。两个轨道都选择 `Recordly-arm64.dmg`，校验 GitHub 为该资产提供的 SHA-256、签名、Team ID、bundle ID 和所报版本。Intel-only 包、ZIP、blockmap 和测试资产不进入该路径。带 Mac App Store 收据的副本仍由商店更新。

早期 `v1.0.2` 和 `v1.1.0` 官网 ARM64 DMG 内是 `dev.recordly.app`、短版本 `1.0.0`，并采用 ad-hoc 签名。Duo 可显示更新和日志。这些副本没有 Team ID，须先手动换到厂商签名的版本，后续才能一键。相应 tag 的构建配置曾列出上游 OpenScreen 的 bundle ID，实际下载的两个包均未使用该 ID，因此没有登记 BundleIDMigration。

## 更新日志

两个轨道直接复用 GitHub Release 的 Markdown 正文。1.4.0 列出 Features 与 Bug fixes，2.0.0-beta.3 列出该实验版的 Diff。

## 历史与实测

2026-12-05 检查了官方 arm64 1.3.3、1.4.0 和 2.0.0-beta.3。三个包的短版本和构建版本均对应发布版本，Team 为 `54QUWA9PZA`，严格签名和 Gatekeeper 公证检查通过。旧版 Duo 在 VM 中检查 1.3.3 时没有应答源。

Apple Silicon macOS 27.2 VM 通过签名 Release CLI 将关闭的 1.3.3 原地更新为 1.4.0。启用实验设置后再更新到 2.0.0-beta.3。结构化日志分别显示 16 项和 8 项。尾逗号导致设置无效时保持正式轨。退出实验轨后保留较新的实验版副本。两次换包均通过严格签名、公证和版本复查。未实测正在录制或运行中的应用更新。

## 夜扫覆盖

`duo verify` 和 `duo verify-install` 从 GitHub 注册表枚举 `github:webadderallorg/Recordly:stable` 和 `github:webadderallorg/Recordly:beta`。两个检查目标均使用官网 ARM64 DMG。GitHub 正文和版本来自同一发布条目。

2026-12-05 当前轨道的在线检查与全部 ARM64 安装包检查通过。

[官方发布](https://github.com/webadderallorg/Recordly/releases) · [厂商实验轨配置](https://github.com/webadderallorg/Recordly/blob/v1.4.0/electron/updateChannel.ts)
