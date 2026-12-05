# Notes Better

官网直装副本从 2.1.0 起使用 `io.github.nuttyartist.notes`。Duo 从 GitHub 正式发布读取版本、匹配官网 `Notes.<version>.dmg` 并解析同一发布的 Markdown 更新日志。最新 2.3.1 的同名 DMG 是通用包，另有带架构标记的 Intel DMG，后者不参与选择。厂商用不同文件名发布的其他架构包由用户按需下载。带商店收据的副本由现有 App Store 路径处理。

## 早期副本

1.5.0 和 2.0.0 的官网包使用通用 Qt 模板 ID `com.yourcompany.Notes`，缺少可供扫描器比较的短版本。1.5.0 未签名。2.0.0 的 Team 为 `5CTP269472`，但 Gatekeeper 判定未公证。该通用 ID 不能区分不同应用，版本边界也无法从这些包读取，因此这组副本须手动升级。历史数据迁移须通过厂商应用处理。

2.1.0、2.2.0、2.3.0 和 2.3.1 已实查使用现有 ID 和 Team `5CTP269472`。2.3.0 的 `Notes.2.3.0.dmg` 是 Intel 包，同版另有 Qt 6 通用包，两者都可通过现有 ID 检测 2.3.1。历史的 `v0.8.0-beta` 是模板 ID 时代的预发行版。当前厂商发布记录没有使用生产 ID 的独立测试轨。

## 历史与实测

2026-12-05 在 Apple Silicon macOS 27.2 VM 检查官方 1.5.0、2.0.0、2.1.0、2.2.0、2.3.0 和 2.3.1。2.1.0 起的样本通过严格签名和 Gatekeeper，2.3.0 的两种架构包均通过。旧版 Duo 检查 Intel 2.3.0 时没有应答源或日志。

## 夜扫覆盖

GitHub 检测与安装包核验由现有注册表枚举，标识分别为 `github:nuttyartist/notes:stable` 和 `install:github:nuttyartist/notes:stable`。

[厂商发布记录](https://github.com/nuttyartist/notes/releases) · [官网](https://get-notes.com/)
