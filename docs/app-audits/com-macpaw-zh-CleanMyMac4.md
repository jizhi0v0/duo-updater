# CleanMyMac X 中国版

## 更新检测

中国版的 Bundle ID 是 `com.macpaw.zh.CleanMyMac4`。官网 DMG 和两个 DevMate ZIP 内均无 SUFeedURL。用此 ID 对应的 [DevMate 更新源](https://updates.devmate.com/com.macpaw.zh.CleanMyMac4.xml) 补足 Sparkle 地址。仅在缺少声明时生效。CleanMyMac 5 使用另一个 ID 和更新站点，不能把中国版指向 5 的安装包。商店购买的副本由商店管理。

## 历史与实测

2026-12-12 在 Apple Silicon macOS 27.2 VM 核对 [中国版 DMG](https://dl.devmate.com/com.macpaw.zh.CleanMyMac4/CleanMyMacXChinese.dmg)、4.15.14（41514.0.2512021235）与 4.15.15（41515.0.2611111726）的 ZIP。两个 ZIP 的主应用 Team 均为 `S8EX82NJP6`，严格验签及 Gatekeeper 通过。原先两个 ZIP 均无来源。补足地址后 channel-verify 对旧包报 4.15.15，对新版报最新。版本和构建号分别对应 shortVersionString 和 version。

## 一键安装

4.15.15 提供 126585829 字节的完整 ZIP，未给 4.15.14 提供差分。旧条目有 delta 链接。当前条目没有 EdDSA 签名，仍需通过应用的 Developer ID 和目标版本校验。

## Changelog

跟随 DevMate 的 releaseNotesLink 读取对应构建的累计历史。[4.15.15 中文页](https://updates.devmate.com/releasenotes/41515.0.2611111726/zh-Hans/com.macpaw.zh.CleanMyMac4.html) 和[默认页](https://updates.devmate.com/releasenotes/41515.0.2611111726/com.macpaw.zh.CleanMyMac4.html) 都以 4.15.15 的修复记录开头，其后是 4.15.14 等旧版。按页面中的产品版本分组，保留分类标题、列表和早期版本的段落，排除页尾介绍及通往其他产品版本的链接。

## 夜扫覆盖

`feed:com.macpaw.zh.cleanmymac4` 检查目录地址，`changelog:com.macpaw.zh.CleanMyMac4:-` 检查结构化日志。整包检查解析直装版本并验证归档，结果为 `install:sparkle:com.macpaw.zh.CleanMyMac4:stable`。

4.15.14 无 SUPublicEDKey，单列 `install:sparkle:com.macpaw.zh.CleanMyMac4:stable:legacy-no-key`。4.15.15 带有公钥，当前清单的 ZIP 缺少对应的 EdDSA 签名，有公钥的检查报签名警告。保留该项监控，不能据此推断带公钥的 4.15.15 能无缝升级至未来版本。

VM 使用签名 Release CLI 在应用关闭和运行时分别从 4.15.14 原位升级至 4.15.15。两次均生成备份、严格验签及公证通过，更新后显示最新。运行中换包后由 duo restart 重启成功。

补充日志解析后，VM 用官网 DMG 复检，面板显示 40 个版本，4.15.15 的「修复了」下有 1 条记录。
