# 为知笔记

## 覆盖范围

[官网](https://www.wiz.cn/)的 [Mac 下载入口](https://url.wiz.cn/u/mac64_new) 指向 WizNote 桌面版的 x64 镜像。直装包的 Bundle ID 为 `cn.wiznote.desktop`，Team ID 为 `KCS8N3QJ92`。[同一服务器的 arm64 DMG](https://get.wiz.cn/x/wiznote-desktop-0.1.107-mac-arm64.dmg) 对应 [Homebrew wiznote](https://formulae.brew.sh/cask/wiznote) 的 Apple Silicon 下载，Homebrew 安装的副本仍归 Homebrew 管理。旧的 [Qt 客户端](https://github.com/WizTeam/WizQTClient/blob/master/build/osx/Info.plist) 使用 `cn.wiz.wiznoteformac`，没有据此把另一套客户端迁到 Electron。

## 更新检测与一键安装

应用内 `app-update.yml` 指向 `https://get.wiz.cn/x/`，指定 `channel: latest`。[正式版清单](https://get.wiz.cn/x/latest-mac.yml) 提供 x64 与 arm64 两个完整 ZIP。Duo 的 Electron 源按架构选 arm64，校验该文件的 SHA-512，跳过清单顶层 `path` 指向的 x64 文件。未见单独的系统分轨或差分包。当前 arm64 包要求 macOS 10.12 或更高。相邻的 `beta-mac.yml` 返回 404，官网未列出公开 Mac 测试版。

## Changelog

清单只提供发布日期，没有更新说明。未找到可与该桌面版版本号对应的公开日志。
`changelog pane  none — the pane says there are no release notes`

## 真包验证

2026-12-13，Apple Silicon macOS 27.2 VM 实测 0.1.100 和 0.1.107 两份 arm64 DMG。短版本与构建号一致，Team 相同，深度严格验签和公证通过。0.1.100 通过 `channel-verify --expect stable` 检出 0.1.107，下载为 `wiznote-desktop-0.1.107-mac-arm64.zip`。检查 x64 ZIP 的配置，Bundle ID 和源地址相同，未实测 x64 副本升级。

[0.1.106 的 arm64 DMG](https://get.wiz.cn/x/wiznote-desktop-0.1.106-mac-arm64.dmg) 在应用关闭和运行时都通过 `duo install` 原位升到 0.1.107，备份保留 0.1.106，严格验签、公证和版本复查均通过。关闭轮未启动应用。运行轮调用 `duo restart` 后旧进程 15281 退出，新进程 15805 保持运行。WizNote 的自更新器缓存目录增长至约 96 MB，未核实其中的整包和完成标记。两次均由 Duo 实际下载，未观察到降级或替换竞态。

## 夜扫覆盖

`AuditedUpdateFeeds` 登记 `electron:cn.wiznote.desktop:stable`，由 `duo verify-install --full --only cn.wiznote.desktop` 检查 `install:electron:cn.wiznote.desktop:stable`。

虚拟机完整验证通过 1 项，ZIP 为 93,059,512 字节，包内标识和 Team 一致。

## 如何复验

旧版运行 `feed-discover` 会得到 `electronVersionMismatch`，因为单版本清单只列出新版。使用完整检测链和实际安装结果验证旧版到新版本的路径。

使用隔离的 Apple Silicon 虚拟机，拷贝正式版应用到 `/Applications`。先用 `channel-verify <应用路径> --expect stable` 核对清单和下载，再执行 `duo install cn.wiznote.desktop --yes --json`。运行轮调用 `duo restart cn.wiznote.desktop`，核对旧进程退出，最后用 `duo check cn.wiznote.desktop --all --json` 和 `duo backups --json` 复查版本及备份。
