# Budsy

## 基本信息与覆盖清单

[Budsy](https://vedatkilic.github.io/budsy/) 是 Galaxy Buds for Mac 的新名称。[1.5.0 发布说明](https://github.com/vedatkilic/budsy/releases/tag/v1.5.0)解释了改名、首次 Developer ID 签名、蓝牙授权和登录项的变化。2026-12-27 核对了全部 16 个公开标签的 DMG，均为 arm64，最低系统版本为 macOS 14.0。未发现独立预览轨或停服公告。

| 观测版本 | Bundle ID | 构建号 | 签名与更新方式 |
|---|---|---|---|
| 1.0.0 至 1.2.1 | `com.nivorbit.budsapp` | 1 至 7 | 无 Team，提示新版并打开发布页 |
| 1.3.0 至 1.4.2 | `com.nivorbit.galaxybuds` | 8 至 11 | 无 Team，提示新版并打开发布页 |
| 1.5.0 至 1.6.2 | `com.nivorbit.budsy` | 12、14 至 17 | Team `79S4TUX86W`，五个版本均通过严格签名和公证检查，可用 DMG 更新 |

旧版和新版同时更换了应用 ID 和签名身份。`BundleIDMigration` 要求相同 Team，`publishedDigestOnly` 也不能授权跨 ID 替换。旧 ID 只关联新版检测和日志。按厂商说明，迁移后需要重新允许蓝牙访问，原先使用登录项的用户还要重新启用该功能。

[官方 Homebrew tap](https://github.com/vedatkilic/homebrew-tap/blob/main/Casks/budsy.rb) 安装同一 DMG，已由 Homebrew 管理的副本沿用其更新路径。[构建配置](https://github.com/vedatkilic/budsy/blob/main/project.yml)还定义了相同 ID 的 App Store 版本。美、中、英、土四个店面按 ID 查询均未找到记录。有商店收据时由商店处理，GitHub 源和日志规则均跳过该副本。

## 更新检测与 Changelog

[应用检查器](https://github.com/vedatkilic/budsy/blob/main/Sources/App/UpdateChecker.swift)读取[公开最新版本](https://api.github.com/repos/vedatkilic/budsy/releases/latest)并打开发布页。Duo 对比标签中的数字版本和 `CFBundleShortVersionString`，仅接受同一标签目录下的 `Budsy-<版本>.dmg`。Duo 从最近 40 条发布记录中按版本降序选择明确标为非草稿、非预发布且带对应磁盘映像的正式版。三组 ID 共用[GitHub 发布说明](https://api.github.com/repos/vedatkilic/budsy/releases?per_page=40)，按同样的磁盘映像条件筛选并解析 Markdown。旧名称下的发行包不进入 Budsy 版本列表。将单独占行的加粗分类转成 Markdown 小标题，去掉重复的安装步骤。1.6.1 保留两类变更，1.6.2 只有一组，面板直接展示两条更新。

```text
    changelog pane  recipe changelog:com.nivorbit.budsy:-: 5 entries; newest 1.6.2: 2 items, headings []; first items ["**See which Budsy you're running.** The ", "**Update notices.** Budsy checks GitHub "]
```

## 一键安装

[打包脚本](https://github.com/vedatkilic/budsy/blob/main/package.sh)把完整应用打包成 DMG 和供 Nix 等工具使用的 ZIP。Duo 选择人人可下载的公开正式版 DMG，检查 GitHub 提供的 SHA-256、代码签名、Team、Bundle ID 与包内营销版本。1.6.2 检查器只打开发布页，未见应用自身的增量更新或整包暂存机制。发布列表只提供整包，Duo 不复用其他下载。

## 夜扫覆盖

- 当前 ID 由 `github:vedatkilic/budsy:stable`、`install:github:vedatkilic/budsy:stable` 和 `changelog:com.nivorbit.budsy:-` 覆盖。
- 旧 ID 由 `github:vedatkilic/budsy:stable:budsapp`、`github:vedatkilic/budsy:stable:galaxybuds`、`changelog:com.nivorbit.budsapp:-` 和 `changelog:com.nivorbit.galaxybuds:-` 覆盖。两条手动迁移规则不另行检查安装包。

## 历史与实测

16 份 DMG 的 SHA-256 均与 GitHub 资产记录一致。[1.6.1](https://github.com/vedatkilic/budsy/releases/download/v1.6.1/Budsy-1.6.1.dmg) 和 [1.6.2](https://github.com/vedatkilic/budsy/releases/download/v1.6.2/Budsy-1.6.2.dmg) 的构建号分别为 16 和 17。后者为 1,152,967 字节，SHA-256 为 `319dfadae457f54e738d4f369af402168b4e2b8e5c7e2c5cc3504f4552cf12b7`。`feed-discover` 未发现 Sparkle、electron-builder 或 MyGo 源。`channel-verify` 将 1.0.0、1.4.2 和 1.6.1 指向 1.6.2，1.6.2 不再提示更新。`duo verify` 的三条 GitHub 规则和三条日志均通过，`duo verify-install --full` 检查了唯一的一键安装包。退出及运行中升级按提交记录在关联 [#2741](https://github.com/jizhi0v0/duo-updater/issues/2741) 的 PR 中。

## 如何复验

对上述磁盘映像运行 `check-bundle.sh --diff`，逐个执行 `channel-verify <DMG> --expect stable`。运行 `duo verify --only com.nivorbit` 及 `duo verify-install --full --only com.nivorbit.budsy`。用隔离的 1.6.1 副本验证升级到 1.6.2，检查签名、版本、备份与更新后状态。两个旧 ID 应只显示手动更新。
