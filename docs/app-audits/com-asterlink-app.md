# 文析助手（AsterLink）

## 基本信息

- Bundle ID 为 `com.asterlink.app`。观测版本为 2.4.5（构建 245）和 2.6.0（构建 260）。
- 当前 [macOS arm64 DMG](https://github.com/z7786/wenxi/releases/download/v2.6.0%2B260/asterlink-2.6.0%2B260-macos-arm64-test.dmg) 要求 macOS 11.0，支持 Apple Silicon。
- 公开包采用 ad-hoc 签名，标识与 Bundle ID 一致，没有 Team ID。

## 覆盖清单

对照了 [GitHub 发布记录](https://github.com/z7786/wenxi/releases)和 2.2.0、2.4.5、2.6.0 三个版本的官方安装包。三者的 Bundle ID 相同，均无 `SUFeedURL`。未发现需单独管理的常驻辅助应用或后台服务。Homebrew 官方 cask 列表和中国区 Mac App Store 按名称或标识查询均未见对应产品。带商店回执或由软件包管理器托管的副本仍由各自的来源处理。

[项目说明](https://github.com/z7786/wenxi#下载)将 macOS 包标为测试版。唯一公开的 Mac 路线在 GitHub 正常发布标签下提供 `-test` 包，并没有同标签下另一个 Mac 正式包。[客户端](https://github.com/z7786/wenxi/blob/main/lib/data/github_update_service.dart)读取 GitHub 最新发布，但[包选择逻辑](https://github.com/z7786/wenxi/blob/v2.4.5%2B245/lib/domain/github_update.dart#L217-L220)会跳过含有 test 的 Mac 文件。运行时暂缓安装的用户可通过 Duo 前往 GitHub 发布页获取这个版本。

## 检测与一键更新

Duo 读取 [GitHub 最新发布](https://api.github.com/repos/z7786/wenxi/releases/latest)。从 `v2.6.0+260` 只取短版本 2.6.0，后缀 260 是构建号。下载规则限定 `asterlink-<版本>+<构建>-macos-arm64-test.dmg`，拒绝 x64、ZIP、其他平台和缺少 test 标志的文件。

只有开启按摘要更新选项后才提供一键替换。下载需有 GitHub 发布的 SHA-256，应用需通过标识、短版本和严格签名校验。已存在的开发者签名不会被无团队的包替换。独立的 Gatekeeper 评估拒绝未公证的包。

| 项目 | 客户端行为 | 发布内容 | Duo 行为 |
| --- | --- | --- | --- |
| 增量更新 | 内置更新器跳过测试镜像 | 未见 macOS 差分文件 | 下载完整 DMG |
| 已缓存安装包 | 没有符合内置选择规则的 Mac 镜像 | 对应版本提供独立下载 | 重新下载并验证 SHA-256 |

## 更新日志

以 [GitHub 发布说明](https://github.com/z7786/wenxi/releases/tag/v2.6.0%2B260)构建 Markdown 条目，过滤预览和不符合标签格式的发布，版本与检测使用同一捕获规则。

旧版的实际输出如下。

`changelog pane  recipe changelog:com.asterlink.app:-: 11 entries; newest 2.6.0: 9 items, headings []; first items ["播放保留双指缩放，三指和四指触摸立即撤回本轮变换。播放器新增字幕文字颜色设置，同", "WebDAV 上传成功后清理 Android 文件选择器的缓存副本，失败时保留供", "收藏恢复后显示内容和分类，缺少账号的收藏可从收藏页关联后打开。"]`

## 夜扫覆盖

版本、日志和安装包分别由 `github:z7786/wenxi:stable`、`changelog:com.asterlink.app:-` 与 `install:github:z7786/wenxi:stable` 枚举。签名 Release CLI 的版本和日志样本检查通过。完整验包下载了 49,579,912 字节，未跳过。

## 历史与实测

2026-12-14 对照了[上一版](https://github.com/z7786/wenxi/releases/tag/v2.4.5%2B245)和[当前版](https://github.com/z7786/wenxi/releases/tag/v2.6.0%2B260)的 Mac 整包。两者严格签名校验通过，当前包的 SHA-256 与 GitHub 一致，为 `23979bf8f5bf98fbf97d2bd6ae91cf5093a94e40a2270f229cbef10945764d33`。

| 起始状态 | 版本与构建 | 安装耗时 | 下载字节 | inode | 结果 |
| --- | --- | --- | --- | --- | --- |
| 关闭 | 2.4.5 (245) → 2.6.0 (260) | 0m29.586s | 49,579,912 | 1191737 → 1193469 | 保持关闭，关闭摘要更新时拒绝写入 |
| 运行 | 2.4.5 (245) → 2.6.0 (260) | 0m13.230s | 49,579,912 | 1195843 → 1197602 | 重启后 PID 22086 → 22154 |

虚拟机上，旧版检测到 GitHub 更新，当前版显示已是最新。签名 Release CLI 在两轮中均返回 `applied=true`，备份列表中有旧版。运行时再用 `duo restart` 重启。替换后验证了严格签名并再次检测，均为最新。测试结束后清理测试应用和备份，恢复设置。

## 如何复验

在隔离的 Apple Silicon macOS 虚拟机里分别对两个包执行 `channel-verify`。安装旧副本，用签名 Release CLI 运行 `duo check com.asterlink.app`，分别在应用关闭和运行时执行 `duo install com.asterlink.app --yes`，核对版本、文件标识和 `codesign --verify --deep --strict`，重新检测确认结果。
