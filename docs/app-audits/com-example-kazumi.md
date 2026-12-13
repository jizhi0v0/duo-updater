# Kazumi

## 基本信息

- Bundle ID 为 `com.example.kazumi`。观测版本为 2.4.9（构建 20409）和 2.5.0（构建 20500）。
- [官方发布](https://github.com/Predidit/Kazumi/releases)的 macOS 通用 DMG 包含 arm64 和 x86_64。当前包要求 macOS 12.0，低于 Duo 的 macOS 15 下限。
- 应用采用 ad-hoc 签名，没有 Team ID。签名标识与 Bundle ID 相同。

## 覆盖清单

[发布流程](https://github.com/Predidit/Kazumi/blob/main/.github/workflows/release.yaml)给 macOS 单独打包。1.2.6、1.4.7、2.4.9、2.5.0 的 DMG 使用同一应用标识，均无 `SUFeedURL`，未见常驻辅助应用或独立安装的服务。检索到的 147 个发布标签都是纯数字分段的正式版。按名称查询 Homebrew 官方 cask 和按标识查询中国区 Mac App Store 均未找到对应条目。商店回执和软件包管理器托管的副本仍由各自来源优先处理。

[应用更新器](https://github.com/Predidit/Kazumi/blob/main/lib/services/update/auto_updater.dart) 从[项目镜像](https://github.com/Predidit/Kazumi/blob/main/lib/request/config/api_endpoints.dart)读取版本，macOS 下载完成后用系统打开 DMG。镜像与 GitHub 在本次核对时均指向 2.5.0。

## 检测与一键更新

Duo 读取 [GitHub 最新正式版](https://api.github.com/repos/Predidit/Kazumi/releases/latest)，以标签对应短版本，只选择 `Kazumi_macos_<版本>.dmg`。公开版本对所有用户相同。用户在设置中允许按发布摘要更新后，Duo 才能原位替换应用。关闭该选项后仍可检测更新。Duo 校验 GitHub 发布的 SHA-256、包内标识、版本及签名封印，保留对已有开发者签名副本的保护。此途径不代表通过 Apple 公证。

| 项目 | 客户端行为 | 发布内容 | Duo 行为 |
| --- | --- | --- | --- |
| 增量更新 | 打开 DMG | 实测仅一个 macOS 整包 | 下载完整 DMG |
| 已缓存安装包 | 自行下载安装包 | 无可核验的本地完成记录 | 摘要路径重新下载并校验 |

## 更新日志

从 [GitHub 发行说明](https://github.com/Predidit/Kazumi/releases/tag/2.5.0)读取 Markdown 列表，按正式版标签筛选。

旧版检测输出如下。

`changelog pane  recipe changelog:com.example.kazumi:-: 40 entries; newest 2.5.0: 7 items, headings []; first items ["现在追番页优先显示个人评分 (#2928) (@mority398)", "现在 windows 便携版支持自动更新 (#2437 #2744 #2881)", "新增 brotli 与 zstd 压缩流支持 (@Predidit)"]`

## 夜扫覆盖

版本、日志和安装包分别由 `github:Predidit/Kazumi:stable`、`changelog:com.example.kazumi:-` 和 `install:github:Predidit/Kazumi:stable` 枚举。签名 Release CLI 的 `duo verify --samples` 通过版本与日志检查，`duo verify-install --full` 完整检查了 56,409,985 字节的 DMG，未跳过验包。

## 历史与实测

2026-12-13 核对了[上个正式版](https://github.com/Predidit/Kazumi/releases/tag/2.4.9)和[当前版](https://github.com/Predidit/Kazumi/releases/download/2.5.0/Kazumi_macos_2.5.0.dmg)。两份包的严格签名校验均通过。2.5.0 的实测 SHA-256 与 GitHub 一致，为 `c06432810558585bdaadd0c3e3c3cad4d290d3982a2870746a06f9caa5617a1c`。

两份正式版在 Apple Silicon macOS 27.2 虚拟机中都由 GitHub 应答。2.4.9 显示可更新到 2.5.0，2.5.0 显示已是最新。

| 起始状态 | 版本与构建 | 安装耗时 | 下载字节 | inode | 结果 |
| --- | --- | --- | --- | --- | --- |
| 关闭 | 2.4.9 (20409) → 2.5.0 (20500) | 0m12.825s | 56,409,985 | 1138740 → 1139788 | 保持关闭，关闭摘要更新时拒绝写入 |
| 运行 | 2.4.9 (20409) → 2.5.0 (20500) | 0m14.986s | 56,409,985 | 1140390 → 1141416 | 重启后 PID 16317 → 16399 |

签名 Release CLI 在两轮中均完成原位替换，报告 `applied=true`，备份记录含旧副本。运行中的应用随后用 `duo restart` 重新打开。替换后严格签名校验通过，重新检测均为最新。独立的 Gatekeeper 评估拒绝未公证的包。测试结束后清理了测试副本、备份并恢复原设置。

## 如何复验

用 `channel-verify` 分别检查两份 DMG。将旧版复制到隔离的 macOS 虚拟机，用签名 Release CLI 运行 `duo check com.example.kazumi`。分别在应用关闭和运行时执行 `duo install com.example.kazumi --yes`，核对文件标识、两段版本和 `codesign --verify --deep --strict`，再运行同一检查确认升级结果。
