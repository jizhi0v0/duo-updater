# Notes Better（Notes FOSS）

Notes 2.1.0 起的直装副本使用 `io.github.nuttyartist.notes`。Duo 从 GitHub 正式发布读取版本、匹配官网 `Notes.<version>.dmg` 并解析同一发布的 Markdown 更新日志。一键更新核对签名包里的短版本是否与标签对应。最新 2.3.1 的同名 DMG 是通用包，另有带架构标记的 Intel DMG，后者不参与选择。厂商用不同文件名发布的其他架构包由用户按需下载。有 Homebrew 所有权的副本由 Brew 更新，带商店收据的副本走 App Store 路径。

## Notes FOSS 与 Daino Notes

2.1.0 至 2.2.1 的内置更新器读 `UPDATES.json`，现在指向 Daino Notes 3。2.3.0 起的 FOSS 版改用 `UPDATES_FOSS.json`。Duo 对现有 `io.github.nuttyartist.notes` 始终提供同身份的 Notes FOSS 更新。Daino Notes 3 的独立身份是 `io.github.nuttyartist.daino_notes`，其分发和数据迁移由厂商应用处理。

## 早期副本

0.8.0 Beta、1.5.0 和 2.0.0 的官网包使用通用 Qt 模板 ID `com.yourcompany.Notes`，缺少可供扫描器比较的短版本。1.5.0 未签名。2.0.0 的 Team 为 `5CTP269472`，但 Gatekeeper 判定未公证。该通用 ID 不能区分不同应用，版本边界也无法从这些包读取，因此这组副本须手动升级。历史数据迁移须通过厂商应用处理。

2.1.0、2.2.0、2.3.0 和 2.3.1 已实查使用现有 ID 和 Team `5CTP269472`。2.3.0 的 `Notes.2.3.0.dmg` 是 Intel 包，同版另有 Qt 6 通用包，两者都可通过现有 ID 检测 2.3.1。历史的 `v0.8.0-beta` 是模板 ID 时代的预发行版。当前厂商发布记录没有使用生产 ID 的独立测试轨。

## 历史与实测

2026-12-05 在 Apple Silicon macOS 27.2 VM 检查官方 1.5.0、2.0.0、2.1.0、2.2.0、2.3.0 和 2.3.1。2.1.0 起的样本通过严格签名和 Gatekeeper，2.3.0 的两种架构包均通过。旧版 Duo 检查 Intel 2.3.0 时没有应答源或日志。

Developer ID 签名的首轮 Release CLI 将退出中的通用 2.3.0 原地更新到通用 2.3.1。严格签名与 Gatekeeper 验收通过。生产日志面板解析出 2 项。Intel 2.3.0 样本也检测到同一个 2.3.1 通用包。测试未启动 Notes 验证数据库迁移。

## 夜扫覆盖

GitHub 检测与安装包核验由现有注册表枚举，标识分别为 `github:nuttyartist/notes:stable` 和 `install:github:nuttyartist/notes:stable`。2026-12-05，VM 的在线规则检查和 2.3.1 通用整包检查均通过。

[Notes FOSS 下载页](https://www.notes-foss.com/download/) · [厂商发布记录](https://github.com/nuttyartist/notes/releases) · [旧清单](https://github.com/nuttyartist/notes/blob/master/UPDATES.json) · [FOSS 清单](https://github.com/nuttyartist/notes/blob/master/UPDATES_FOSS.json) · [Daino Notes 下载页](https://www.get-notes.com/macos-download)
