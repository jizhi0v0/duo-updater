# 智谱清言

## 覆盖范围

[官网](https://chatglm.cn/)的桌面客户端使用 `com.zhipu.chatglm`。[Homebrew chatglm](https://formulae.brew.sh/cask/chatglm) 提供相同的 Universal DMG，受 Homebrew 管理的副本由其自身接管。当前 Mac 版最低系统为 12.0，未见按 macOS 版本、授权或硬件另分发布轨。相邻的 `beta-mac.yml` 与 `alpha-mac.yml` 均返回 404。

## 更新检测与一键安装

应用的 `app-update.yml` 采用 generic provider，基址末尾的 `windows` 是平台共用目录。[Mac 正式版清单](https://sfile.chatglm.cn/apk/xinyu/windows/latest-mac.yml) 同时列出 Universal ZIP 和 DMG，并为各自提供 SHA-512。Duo 沿用通用 Electron 源，读取公开清单版本，选择 ZIP，核对该条目的摘要和签名身份。清单未给出独立差分包。

## Changelog

公开清单只有发布日期，无正文。未找到按 Mac 客户端版本列出的公开日志。
`changelog pane  none — the pane says there are no release notes`

## 真包验证

2026-12-13，Apple Silicon macOS 27.2 VM 验证 Universal DMG 2.0.9（构建 2.0.9），Developer ID Team 为 `8A5X4JJ39T`。深度严格验签和公证通过。`channel-verify --expect stable` 实测命中 Electron，选择 `chatglm_2.0.9_darwin_universal.zip`，判为最新，日志面板无版本说明。本次清单含 `stagingPercentage: 20`。Duo 显示公开清单版本，不代表该设备已获厂商自动推送。

2026-12-14，在同一虚拟机用[官网旧版 2.0.7](https://sfile.chatglm.cn/apk/xinyu/windows/chatglm_2.0.7_universal.dmg) 分别验证应用关闭与运行时的原位升级，两轮均装到 2.0.9。旧版与新版 Bundle ID、Team 和 Universal 架构一致。关闭轮没有拉起应用。运行轮第一次未读取到中文进程名对应的 PID，改用 `NSRunningApplication` 按应用路径和标识复跑。`duo restart` 将 20861 切换为 21045，两个进程都核对了可执行文件路径。没有登录账户或发起对话。

## 夜扫覆盖

`AuditedUpdateFeeds` 登记 `electron:com.zhipu.chatglm:stable`，由 `duo verify-install --full --only com.zhipu.chatglm` 检查 `install:electron:com.zhipu.chatglm:stable`。

虚拟机完整验证通过 1 项，ZIP 为 218,297,960 字节，包内身份标识及 Team 一致。

## 如何复验

旧版运行 `feed-discover` 会得到 `electronVersionMismatch`，因为单版本清单只列出新版。使用完整检测链和实际安装结果验证旧版到新版本的路径。

使用隔离的 Apple Silicon 虚拟机，拷贝正式版应用到 `/Applications`。先用 `channel-verify <应用路径> --expect stable` 核对清单和下载，再执行 `duo install com.zhipu.chatglm --yes --json`。运行轮调用 `duo restart com.zhipu.chatglm`，核对旧进程退出，最后用 `duo check com.zhipu.chatglm --all --json` 和 `duo backups --json` 复查版本及备份。
