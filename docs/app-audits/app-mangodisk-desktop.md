# MangoDisk

| 副本 | 检测 | 一键升级 | 更新日志 |
| --- | --- | --- | --- |
| 官网和 GitHub 正式版 `app.mangodisk.desktop` | GitHub 正式发布 | 同团队通用 DMG 或下述已核实的单向迁移 | 最新发布的中英文结构化日志 |
| 早期正式版 1.x | 与当前正式版共用 Bundle ID 和版本格式 | 旧团队副本见下方迁移范围 | 同上 |
| Homebrew `mangodisk` cask | 官方 tap 和 Homebrew Core cask 都标记 `auto_updates`，可按现有回退策略查询应用更新源 | 按 DuoUpdater 的现有 cask 所有权及回退策略处理 | GitHub 回退源使用同一份日志 |

2026-12-10 核查的 29 个公开发布均为正式版，每个版本都有一个桌面通用 DMG。厂商仅发布这一款 macOS 桌面产品。官网下载页也列有独立命令行工具，使用不同的资产名和文件格式。美国区 Mac App Store 搜索未找到同一 Bundle ID。 [厂商下载页](https://mangodisk.app/download) · [GitHub Releases](https://github.com/harry0703/MangoDisk/releases) · [官方 tap](https://github.com/harry0703/homebrew-tap/blob/main/Casks/mangodisk.rb) · [Homebrew Core cask](https://formulae.brew.sh/cask/mangodisk)

## 更新检测与安装

使用 GitHub 的公开正式发布。仓库的 `vX.Y.Z` 标签与真包短版本和构建号一致，锚定的版本规则排除带 RC 和 Beta 后缀的标签。DMG 名与版本对应，规则只选择 `MangoDisk-X.Y.Z-macos.dmg`。GitHub 发布记录内的 SHA-256 与该 DMG 一起进入安装流程。安装继续执行原厂签名、Team、Bundle ID 和架构校验。

本路线取所有用户均可手动下载的公开正式包。官网下载页和 GitHub 的 3.0.0 DMG 下载结果字节一致。2026-12-10 厂商 Tauri 自更新对 1.0.0、2.1.2 返回 3.0.0，对 3.0.0 返回 HTTP 204。实查的响应使用同一正式版本的独立通用 `.app.tar.gz` 自更新包。 [厂商更新配置](https://github.com/harry0703/MangoDisk/blob/v3.0.0/src-tauri/tauri.conf.json) · [3.0.0 发布](https://github.com/harry0703/MangoDisk/releases/tag/v3.0.0)

| 能力 | 客户端 | 服务端或文件 | DuoUpdater |
| --- | --- | --- | --- |
| 架构与系统 | 三版真包均为 universal，声明 macOS 10.13 起 | 官方当前说明要求 macOS 12.5 起，官网及 GitHub 当前 DMG 是同一文件 | 支持的 Apple Silicon macOS 15 或以后可使用同一 DMG |
| 增量更新 | Tauri 更新器读取厂商端点 | 实测返回完整的通用应用归档 URL | 下载对应版本的公开完整 DMG |
| 厂商已下载归档 | Tauri 2.13.2 把下载内容保存在进程内存，供随后的显式 `install()` 调用 | 自更新归档与公共 DMG 格式及字节不同 | 使用公共 DMG，无可复用的厂商磁盘缓存 |

所查 DMG 内只有可拖放应用，没有安装器、嵌套应用或系统扩展。 [厂商公开说明](https://github.com/harry0703/MangoDisk/tree/v3.0.0) · [下载及安装调用](https://github.com/harry0703/MangoDisk/blob/v3.0.0/src/lib/services/updates/app-update-service.ts) · [Tauri 下载实现](https://docs.rs/crate/tauri-plugin-updater/2.13.2/source/src/commands.rs)

## Changelog

直接结构化当前 GitHub 发布说明。3.0.0 共 72 条，保留中英文共 12 个分类标题，其中包括「界面与交互」「资源监控」「磁盘健康与写入趋势」。完整历史可从发布页查看。 [厂商更新日志](https://mangodisk.app/changelog) · [3.0.0 发布说明](https://github.com/harry0703/MangoDisk/releases/tag/v3.0.0)

## 夜扫覆盖

`duo verify --github --only app.mangodisk.desktop` 检查 `github:harry0703/MangoDisk:stable`。`duo verify-install --full --only app.mangodisk.desktop` 用同一规则解析并检查完整 DMG，告警 ID 为 `install:github:harry0703/MangoDisk:stable`。两项都由 GitHub 规则注册表枚举。内联日志随 GitHub 发布读取，可用 `channel-verify` 核对内容和标题。2026-12-10 VM 的版本检查与完整安装包检查通过，完整 DMG 为 38,032,447 字节，架构和签名身份符合预期。

## 签名迁移

2026-12-13，[上游公告](https://github.com/harry0703/MangoDisk/releases/tag/v3.0.0)确认 3.0.0 证书吊销。公告指向的官网下载包与 [3.0.1 GitHub DMG](https://github.com/harry0703/MangoDisk/releases/tag/v3.0.1) 的 SHA-256 均为 `68667ee4e9fadda14e7bc37e91f853e78601fb9fbe94520d1fa342273165eeb5`。用 [3.0.0 配置](https://github.com/harry0703/MangoDisk/blob/v3.0.0/src-tauri/tauri.conf.json)中的公钥验过厂商 Tauri 端点返回的 3.0.1 更新归档签名，应用的 arm64 CDHash 与 DMG 内一致，为 `f51338757d73a58cf96f7c9d4cca683252a15b02`。新版签名为 ZENARKFLOW PTE. LTD. (`KN2J5SSSCM`)。

1.0.0、2.1.2、3.0.0 的 GitHub DMG 摘要均与资产记录一致，但三个旧包都已报证书吊销。仅在已安装端按这三版的 Info.plist 和含签名的主程序 SHA-256 成对识别 `MDQZTEYSXR` 副本。其他旧团队版本仍可检测，因缺少已核实的旧包指纹，需从官网手动换包。下载端要求 Apple Developer ID、指定新团队和签名标识符 `app.mangodisk.desktop`，提权换包时还会复核暂存副本的 CDHash。反向迁移不放行。

## 历史与实测

2026-12-10 只读检查官方 1.0.0、2.1.2 和 3.0.0 DMG。三个真包均为 `app.mangodisk.desktop`，Team `MDQZTEYSXR`，签名严格校验与 Gatekeeper 公证通过。3.0.0 DMG 共 38,032,447 字节，SHA-256 为 `073624faf1dd5b70f9e1627358c3ca4ca999d8bae616cc6cbda4debc773ada17`，与 GitHub 资产摘要及官方 tap 一致。 [1.0.0 发布](https://github.com/harry0703/MangoDisk/releases/tag/v1.0.0) · [2.1.2 发布](https://github.com/harry0703/MangoDisk/releases/tag/v2.1.2) · [3.0.0 发布](https://github.com/harry0703/MangoDisk/releases/tag/v3.0.0)

2026-12-10 在 Apple Silicon macOS 27.2 VM 使用签名 Release CLI。1.0.0 和 2.1.2 关闭时都原地升级到 3.0.0，2.1.2 运行时也成功换包并由 `duo restart` 启动新版。三次升级后都显示已是最新版，严格签名、Team ID 和公证检查均通过。

2026-12-13 在 macOS 27.2 Apple Silicon VM 中，原 CLI 因团队不同拒绝 3.0.0 → 3.0.1。签名迁移修复后，以上三版关闭时均通过 CLI 原地升至 3.0.1。逐一复核版本、签名标识、团队、CDHash、严格签名和公证均通过。给 3.0.0 的 Info.plist 追加换行后安装被拒，主程序和 plist 摘要保持不变。

## 如何复验

对上述三个官网下载包运行 `swift run --package-path application-test channel-verify <DMG> --expect stable`。生产链原先对 2.1.2 返回 `unknown`，日志面板无内容。接入后，1.0.0、2.1.2 通过 GitHub 检出 3.0.0，3.0.0 显示已是最新版。三个版本均在日志面板显示 `source structured: 1 entries; newest 3.0.0: 72 items`。
