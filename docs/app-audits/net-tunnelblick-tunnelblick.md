# Tunnelblick

## 覆盖

官网应用 `net.tunnelblick.tunnelblick` 的 v4 公共 appcast 分 stable 和 beta。更新器按安装包版本中的 beta 标记或 `updateCheckBetas` 选轨，分别请求 `appcast-v4-s.rss` 和 `appcast-v4-b.rss`。配方比较 arm64 条目的构建号。检测和逐版日志接入，安装交由厂商。厂商安装器会安装或更新系统 daemon，并处理配置、权限与运行中的 VPN。通用应用替换路径无法完成这一流程。

旧地址或管理员自定义 feed 留给原应用处理。系统级或包内部署配置声明 feed 覆盖时，Duo 停止使用公开源。包内的测试版选择优先于用户偏好，系统级强制选择优先于两者。已验证的公共 v4 包无独立商店版本。

[厂商选轨源码](https://github.com/Tunnelblick/Tunnelblick/blob/v10.0.3/tunnelblick/TunnelblickInfo.m#L179) · [下载](https://tunnelblick.net/downloads.html) · [日志](https://tunnelblick.net/cRlsNotes.html) · [厂商安装流程](https://tunnelblick.net/cInstallFromCommandLine.html)

## 历史与实测

2026-12-03 在 Apple Silicon macOS 27.3 检查 10.0.2、10.0.3、10.1beta04 的 DMG 与正式 appcast 的 10.0.3 ZIP。四包是同 ID、同 Team `Z2SG5H3HC8` 的公证 universal 包。稳定版与 beta 的包内 `SUFeedURL` 均为没有轨道后缀的地址。实际两条 feed 分别返回 6610 与 6620，且每条 feed 分列 Intel 与 ARM 条目。

## 夜扫覆盖

`vendor:net.tunnelblick.tunnelblick:stable` 与 `vendor:net.tunnelblick.tunnelblick:beta` 自动枚举，按各轨解析官网累积日志。应用内安装包夜扫缺口随手动安装边界保留。
