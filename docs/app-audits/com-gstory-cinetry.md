# Cinetry

## 基本信息

- Bundle ID 为 `com.gstory.cinetry`。观测版本为 0.8.5（构建 49）和 0.8.6（构建 50）。
- 当前 [macOS 通用 DMG](https://github.com/gstory0404/Cinetry/releases/download/0.8.6/Cinetry_0.8.6%2B50_macos.dmg) 要求 macOS 12.0，支持 Apple Silicon。
- 公开包采用 ad-hoc 签名，标识与 Bundle ID 一致，没有 Team ID。

## 覆盖清单

对照了 [GitHub 发布记录](https://github.com/gstory0404/Cinetry/releases)和 0.0.4、0.8.5、0.8.6 三个版本的官方安装包。三者的 Bundle ID 相同，均无 `SUFeedURL`。未发现需单独管理的常驻辅助应用或后台服务。Homebrew 官方 cask 列表和中国区 Mac App Store 按名称或标识查询均未见对应产品。带商店回执或由软件包管理器托管的副本仍由各自的来源处理。

[项目说明](https://github.com/gstory0404/Cinetry#下载)列出 GitHub 正式版和两个网盘的预览版。[官方预览公告](https://t.me/cinetry/89)与[分享目录](https://www.123865.com/s/3tw0Td-AfOkh)列出 Mac 预览包 `Cinetry_0.8.5.2+49_macos.dmg`，另有 0.7.5.9 等四段版本。下载要求登录或付费，另一个镜像连接超时，未能确认包内标识和签名。每个 GitHub 正式版均为三段数字，检测只收录该格式，且只对同样格式的本地短版本提供一键更新。同标识的四段短版本在选择更新源前识别为预览版，跳过正式版检测、日志和安装，用户可查看官方预览公告。没有找到可用于提供预览更新的公开版本接口。

## 检测与一键更新

Duo 读取 [GitHub 最新发布](https://api.github.com/repos/gstory0404/Cinetry/releases/latest)。标签只有短版本。DMG 文件名另含构建号，如 `Cinetry_0.8.6+50_macos.dmg`。0.8.3 没有匹配的 Mac 安装包，现有 GitHub 来源可向前查找带包的正式版。

只有开启按摘要更新选项后才提供一键替换。下载需有 GitHub 发布的 SHA-256，应用需通过标识、短版本和严格签名校验。已存在的开发者签名不会被无团队的包替换。独立的 Gatekeeper 评估拒绝未公证的包。

| 项目 | 客户端行为 | 发布内容 | Duo 行为 |
| --- | --- | --- | --- |
| 增量更新 | 用户可从正式发布页下载整包 | 未见 macOS 差分文件 | 下载完整 DMG |
| 已缓存安装包 | 未发现可核验的客户端完成凭据 | 对应版本提供独立下载 | 重新下载并验证 SHA-256 |

## 更新日志

以 [GitHub 发布说明](https://github.com/gstory0404/Cinetry/releases/tag/0.8.6)构建 Markdown 条目，过滤预览和不符合标签格式的发布，版本与检测使用同一捕获规则。

旧版的实际输出如下。

`changelog pane  recipe changelog:com.gstory.cinetry:stable: 40 entries; newest 0.8.6: 7 items, headings []; first items ["新增播放中可直接切换内核，自动模式也会在播放失败时尝试其他兼容内核", "新增Subsonic 资源库支持浏览和播放歌单", "新增长按倍速支持单独设置"]`

## 夜扫覆盖

版本、日志和安装包分别由 `github:gstory0404/Cinetry:stable`、`changelog:com.gstory.cinetry:stable` 与 `install:github:gstory0404/Cinetry:stable` 枚举。签名 Release CLI 的版本和日志样本检查通过。完整验包下载了 71,309,511 字节，未跳过。

## 历史与实测

2026-12-14 对照了[上一版](https://github.com/gstory0404/Cinetry/releases/tag/0.8.5)和[当前版](https://github.com/gstory0404/Cinetry/releases/tag/0.8.6)的 Mac 整包。两者严格签名校验通过，当前包的 SHA-256 与 GitHub 一致，为 `66fb47c95e20b4215f89110039784c033688ed00d45e6d024626e78ea622a8ce`。

| 起始状态 | 版本与构建 | 安装耗时 | 下载字节 | inode | 结果 |
| --- | --- | --- | --- | --- | --- |
| 关闭 | 0.8.5 (49) → 0.8.6 (50) | 0m53.133s | 71,309,511 | 1185549 → 1188045 | 保持关闭，关闭摘要更新时拒绝写入 |
| 运行 | 0.8.5 (49) → 0.8.6 (50) | 0m45.258s | 71,309,511 | 1189133 → 1190900 | 重启后 PID 21503 → 21588 |

虚拟机上，旧版检测到 GitHub 更新，当前版显示已是最新。签名 Release CLI 在两轮中均返回 `applied=true`，备份列表中有旧版。运行时再用 `duo restart` 重启。替换后验证了严格签名并再次检测，均为最新。测试结束后清理测试应用和备份，恢复设置。

## 如何复验

在隔离的 Apple Silicon macOS 虚拟机里分别对两个包执行 `channel-verify`。安装旧副本，用签名 Release CLI 运行 `duo check com.gstory.cinetry`，分别在应用关闭和运行时执行 `duo install com.gstory.cinetry --yes`，核对版本、文件标识和 `codesign --verify --deep --strict`，重新检测确认结果。
