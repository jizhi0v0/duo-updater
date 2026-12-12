# 印象笔记

审计日期 2026-12-12。中国官网 Mac 正式版，Bundle ID `com.yinxiang.Mac`，Team `7D498F54KM`。

## 覆盖与检测

9.8.8 的签名包声明 [Sparkle appcast](https://update.yinxiang.com/public/ENMacSMD/EvernoteMacUpdate.xml)，通用检测按短版本 9.8.8 和构建号 479020 识别。当前版本最低 macOS 12，Universal。清单还保留 8.2.0 与 9.3.4，未见公开测试版标签、系统上限或其他架构下载。仅覆盖使用此清单的官网副本。国际版 Evernote 和商店版本不改用此源。[Homebrew yinxiangbiji](https://formulae.brew.sh/cask/yinxiangbiji) 也分发官网 ZIP。

## Changelog

清单的 releaseNotesLink 虽标记 en，实际提供[中文 Mac 发布历史](https://update.yinxiang.com/public/ENMacSMD/releaseNotes-en-v9.8.8.html)。按 h3 版本分段，保留 h4 小标题和下属列表。只跟随指定官网目录下的版本说明页。

## 一键安装

沿用 Sparkle 完整 ZIP 路径。9.8.8 清单只有旧式 DSA 签名，包内只有 SUPublicDSAKeyFile，无法做 Ed25519 交叉校验。没有差分项，未验证缓存复用。本次未改变安装路径或测试旧版原位替换。

## 夜扫覆盖

`AuditedUpdateFeeds` 登记 `sparkle:com.yinxiang.Mac:stable`，缺少 Ed25519 公钥的原因列在 `unavailablePublicKeys`。安装包检查为 `install:sparkle:com.yinxiang.Mac:stable`。复验使用 `duo verify-install --full --only com.yinxiang.Mac` 与 `duo verify --changelog --only com.yinxiang.Mac`。

## 真包验证

Apple Silicon macOS 27.2 VM 解压 9.8.8 ZIP，签名严格验证与公证通过。`channel-verify <应用> --expect stable` 命中 Sparkle，显示已是最新版。改动前日志面板显示网页。

同一包接入后显示 40 个版本，最新 9.8.8 含「【会议录音全新上线】」标题和三条内容。VM 实跑 `changelog:com.yinxiang.Mac:-` 与上述安装包检查，完整读取 223,366,235 字节的 ZIP，均无告警。
