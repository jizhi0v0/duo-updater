# Breeze

## 基本信息

- Bundle ID 为 `com.zephyr.breeze`。观测版本为 3.1.2（构建 2226）和 3.1.3（构建 2226）。
- 当前 [macOS 通用 DMG](https://github.com/breeze-project-org/Breeze/releases/download/v3.1.3/Breeze-macOS-v3.1.3.dmg) 要求 macOS 12.0，支持 Apple Silicon。
- 公开包采用 ad-hoc 签名，标识与 Bundle ID 一致，没有 Team ID。

## 覆盖清单

对照了 [GitHub 发布记录](https://github.com/breeze-project-org/Breeze/releases)和 2.12.7、3.1.2、3.1.3 三个版本的官方安装包。三者的 Bundle ID 相同，均无 `SUFeedURL`。未发现需单独管理的常驻辅助应用或后台服务。Homebrew 官方 cask 列表和中国区 Mac App Store 按名称或标识查询均未见对应产品。带商店回执或由软件包管理器托管的副本仍由各自的来源处理。

[客户端更新检查](https://github.com/breeze-project-org/Breeze/blob/main/lib/service/update/check_update.dart)按顺序尝试[项目接口](https://api.windy-78.site/breeze)、CDN 和 GitHub 最新正式版，实测项目接口同样返回 v3.1.3，比较去除 v 的短版本。Mac 的提示框会打开发布页，内置安装按钮只给 Android。近百个发布里有一个仅供 Android 的定制预览标签 `custom-issue-246`，没有对应 Mac 包。

## 检测与一键更新

Duo 读取 [GitHub 最新发布](https://api.github.com/repos/breeze-project-org/Breeze/releases/latest)。短版本不同的 3.1.2 和 3.1.3 共用构建 2226，不能按构建号判断是否需要升级。Duo 使用去掉 v 的标签和带完整版本的 `Breeze-macOS-v<版本>.dmg`。

只有开启按摘要更新选项后才提供一键替换。下载需有 GitHub 发布的 SHA-256，应用需通过标识、短版本和严格签名校验。已存在的开发者签名不会被无团队的包替换。独立的 Gatekeeper 评估拒绝未公证的包。

| 项目 | 客户端行为 | 发布内容 | Duo 行为 |
| --- | --- | --- | --- |
| 增量更新 | 跳转到发布页 | 未见 macOS 差分文件 | 下载完整 DMG |
| 已缓存安装包 | 浏览器处理下载 | 对应版本提供独立下载 | 重新下载并验证 SHA-256 |

## 更新日志

以 [GitHub 发布说明](https://github.com/breeze-project-org/Breeze/releases/tag/v3.1.3)构建 Markdown 条目，过滤预览和不符合标签格式的发布，版本与检测使用同一捕获规则。

## 夜扫覆盖

版本、日志和安装包分别由 `github:breeze-project-org/Breeze:stable`、`changelog:com.zephyr.breeze:-` 与 `install:github:breeze-project-org/Breeze:stable` 枚举。

## 历史与实测

2026-12-14 对照了[上一版](https://github.com/breeze-project-org/Breeze/releases/tag/v3.1.2)和[当前版](https://github.com/breeze-project-org/Breeze/releases/tag/v3.1.3)的 Mac 整包。两者严格签名校验通过，当前包的 SHA-256 与 GitHub 一致，为 `302b8847e66728a0864aee36e2ad52d112a8642369b6bb46fa4f241bf8bb0587`。

## 如何复验

在隔离的 Apple Silicon macOS 虚拟机里分别对两个包执行 `channel-verify`。安装旧副本，用签名 Release CLI 运行 `duo check com.zephyr.breeze`，分别在应用关闭和运行时执行 `duo install com.zephyr.breeze --yes`，核对版本、文件标识和 `codesign --verify --deep --strict`，重新检测确认结果。
