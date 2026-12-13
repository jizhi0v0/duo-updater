# oneAnime

## 基本信息

- Bundle ID 为 `com.example.oneanime`。观测版本为 1.4.6（构建 10406）和 1.4.7（构建 10407）。
- [官方发布](https://github.com/Predidit/oneAnime/releases)的 macOS 通用 DMG 包含 arm64 和 x86_64。当前包要求 macOS 12.0，低于 Duo 的 macOS 15 下限。
- 应用采用 ad-hoc 签名，没有 Team ID。签名标识与 Bundle ID 相同。

## 覆盖清单

[发布流程](https://github.com/Predidit/oneAnime/blob/main/.github/workflows/release.yaml)给 macOS 单独打包。1.2.5、1.4.6、1.4.7 的 DMG 使用同一应用标识，均无 `SUFeedURL`，未见常驻辅助应用或独立安装的服务。检索到的 47 个发布标签都是纯数字分段的正式版。按名称查询 Homebrew 官方 cask 和按标识查询中国区 Mac App Store 均未找到对应条目。商店回执和软件包管理器托管的副本仍由各自来源优先处理。

[版本检查](https://github.com/Predidit/oneAnime/blob/main/lib/utils/utils.dart) 读取 GitHub 的 [latest 端点](https://github.com/Predidit/oneAnime/blob/main/lib/request/api.dart)。发现新版本后，[界面](https://github.com/Predidit/oneAnime/blob/main/lib/pages/my/my_controller.dart)提供 GitHub 发布页入口。

## 检测与一键更新

Duo 读取 [GitHub 最新正式版](https://api.github.com/repos/Predidit/oneAnime/releases/latest)，以标签对应短版本，只选择 `oneAnime_macos_<版本>.dmg`。公开版本对所有用户相同。用户在设置中允许按发布摘要更新后，Duo 才能原位替换应用。关闭该选项后仍可检测更新。Duo 校验 GitHub 发布的 SHA-256、包内标识、版本及签名封印，保留对已有开发者签名副本的保护。此途径不代表通过 Apple 公证。

| 项目 | 客户端行为 | 发布内容 | Duo 行为 |
| --- | --- | --- | --- |
| 增量更新 | 跳转发布页 | 实测仅一个 macOS 整包 | 下载完整 DMG |
| 已缓存安装包 | 由浏览器处理下载 | 无可核验的本地完成记录 | 摘要路径重新下载并校验 |

## 更新日志

从 [GitHub 发行说明](https://github.com/Predidit/oneAnime/releases/tag/1.4.7)读取 Markdown 列表，按正式版标签筛选。

旧版检测输出如下。

`changelog pane  recipe changelog:com.example.oneanime:-: 40 entries; newest 1.4.7: 4 items, headings []; first items ["适配 flutter 3.47", "修复番剧列表无法显示的问题", "修复特定情况下全屏无法退出的问题"]`

## 夜扫覆盖

版本、日志和安装包分别由 `github:Predidit/oneAnime:stable`、`changelog:com.example.oneanime:-` 和 `install:github:Predidit/oneAnime:stable` 枚举。签名 Release CLI 的 `duo verify --samples` 通过版本与日志检查，`duo verify-install --full` 完整检查了 52,415,356 字节的 DMG，未跳过验包。

## 历史与实测

2026-12-13 核对了[上个正式版](https://github.com/Predidit/oneAnime/releases/tag/1.4.6)和[当前版](https://github.com/Predidit/oneAnime/releases/download/1.4.7/oneAnime_macos_1.4.7.dmg)。两份包的严格签名校验均通过。1.4.7 的实测 SHA-256 与 GitHub 一致，为 `7387c820f6bd97bd417c4502efe2d39503a2728e29ebf8e3a95176488a764705`。

两份正式版在 Apple Silicon macOS 27.2 虚拟机中都由 GitHub 应答。1.4.6 显示可更新到 1.4.7，1.4.7 显示已是最新。

| 起始状态 | 版本与构建 | 安装耗时 | 下载字节 | inode | 结果 |
| --- | --- | --- | --- | --- | --- |
| 关闭 | 1.4.6 (10406) → 1.4.7 (10407) | 0m19.305s | 52,415,356 | 1143272 → 1144324 | 保持关闭，关闭摘要更新时拒绝写入 |
| 运行 | 1.4.6 (10406) → 1.4.7 (10407) | 0m18.680s | 52,415,356 | 1145445 → 1146701 | 重启后 PID 16811 → 16982 |

签名 Release CLI 在两轮中均完成原位替换，报告 `applied=true`，备份记录含旧副本。运行中的应用随后用 `duo restart` 重新打开。替换后严格签名校验通过，重新检测均为最新。独立的 Gatekeeper 评估拒绝未公证的包。测试结束后清理了测试副本、备份并恢复原设置。

## 如何复验

用 `channel-verify` 分别检查两份 DMG。将旧版复制到隔离的 macOS 虚拟机，用签名 Release CLI 运行 `duo check com.example.oneanime`。分别在应用关闭和运行时执行 `duo install com.example.oneanime --yes`，核对文件标识、两段版本和 `codesign --verify --deep --strict`，再运行同一检查确认升级结果。
