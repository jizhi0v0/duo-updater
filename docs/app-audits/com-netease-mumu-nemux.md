# MuMu 模拟器 Pro

> 2026-12-12 · P+C · 国内 Apple 芯片版

## 分发与副本

- [国内站](https://mumu.163.com/mac/)及 [Homebrew mumuplayer](https://github.com/Homebrew/homebrew-cask/blob/main/Casks/m/mumuplayer.rb) 使用 `MuMuPlayer.app`。1.10.7（1010007000）、1.10.10（1010010000）均为 arm64，`com.netease.mumu.nemux`，Team `9699UND7H5`，最低系统 11.0，严格签名和公证通过。未见独立 Beta 下载。
- [国际站 Mac 下载](https://api.mumuplayer.com/api/dl/mac?channel=gw-download-mac)实测 1.10.3 为 `MuMu Launcher.app`，同 Team，标识为 `com.netease.mumu.nemux-global.launcher`。国际启动器不使用国内播放器的更新规则。

## 更新检测与日志

[官方 Apple 芯片清单](https://mumu.nie.netease.com/api/mac/pro/appcast/alter?architecture=arm64&version=0.0.0)对 0.0.0、1.3.5、1.8.7、1.9.1、1.10.9、1.10.10 都返回 1.10.10。按短版本比较，要求 `name=player`，归档版本与 `version` 相同，后缀为 `_default.tar.gz`。日志从当前版本的 `releaseNote` 解码 JSON 转义和列表条目。清单的摘要为 32 位十六进制，未作为可信 SHA-256 使用。

## 历史与实测

2026-12-12 在 Apple Silicon macOS 27.2 VM 通过 `channel-verify` 检查国内版上述两个正式包，接入前均无源。
接入后 1.10.7 检出 1.10.10，面板显示一个版本、一条中文截图功能说明。

## 夜扫覆盖

同一 VM 按 `com.netease.mumu.nemux` 筛选，`duo verify` 版本、日志通过，`duo verify-install --full` 校验 629,615,944 字节的 1.10.10 正式版完整归档成功。

## 一键安装

同一 VM 使用 Developer ID 签名 CLI 运行 `duo install com.netease.mumu.nemux --yes`，将未运行的 1.10.7 原位升级至 1.10.10。复检已是最新版，严格签名、Team 及 Gatekeeper 检查通过。未验证模拟器运行中重启或虚拟机数据迁移。
