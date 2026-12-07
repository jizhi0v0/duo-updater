# 迅雷（Thunder）

## 覆盖矩阵

| 发行副本 | 更新检测 | 一键安装 | 结构化日志 |
| --- | --- | --- | --- |
| 官网正式版 `com.xunlei.Thunder` | Sparkle，补全官方 appcast | Sparkle 签名的 universal DMG | 迅雷阳台 Mac 发布公告 |
| Homebrew `thunder` | 同一官网 DMG，cask 标记 `auto_updates` | 现有自更新路由 | 同官网版 |
| [App Store 版](https://apps.apple.com/cn/app/id1503466530?platform=mac) `com.xunlei.mvideo` | App Store | App Store | Apple 商店版本记录 |

## 更新检测

官网正式版样本的 `XLChannelID` 为 `official`。应用内置 Sparkle 及 `SUPublicEDKey`，主 Info.plist 没有 `SUFeedURL`。通过 `SparkleFeedCatalog` 补全[厂商正式 appcast](https://down.sandai.net/mac/thunder/appcast.xml)。appcast 给出独立的短版本与构建号、最低系统版本和 Ed25519 签名，包含与[迅雷产品中心](https://dl.xunlei.com/)相同的 universal DMG。App Store 榜单上的迅雷为支持在 Apple Silicon Mac 上运行的 iPad 应用，商店查询返回单独的 bundle ID。官网发行页及发布公告列出了正式版，未取得其他独立桌面发布轨的样本。

## 一键安装

官网 DMG 的顶层是 `Thunder.app`，复用签名 Sparkle 磁盘映像的更新路径。当前样本内含 `ThunderHelper` 登录项及厂商特权辅助程序。本轮以退出状态下的应用包升级为验收范围。

## Changelog

公开 appcast 只含当前发布说明。发布文章的 [RSS](https://yangtai.xunlei.com/?s=Mac%E8%BF%85%E9%9B%B7&feed=rss2) 提供逐版日期及正文。用 Mac 标题和「更新内容」区块筛选该客户端的条目。当前发布文章被归入「未分类」，因此仅查询「Mac迅雷」分类时会漏掉它。

## 夜扫覆盖

桌面正式版 appcast 通过 `feed:com.xunlei.thunder` 登记。安装包监测为 `install:sparkle:com.xunlei.Thunder:stable`，使用三份官网下载包内相同的 Sparkle 公钥。检测和安装包监测覆盖使用此 appcast 与签名公钥的正式版，商店 iPad 版由 Apple 分发。 安装包夜扫下载 142.5 MB，Ed25519、Bundle ID 和 Team ID 通过检查，无告警。

## 历史与实测

2026-12-07，Apple Silicon macOS 27.2（26B123）VM 只读挂载三份官网下载 DMG。5.20.0（66074）、5.80.8（66675）和 5.80.9（66681）均为 universal、最低 macOS 10.15、Team ID `SXKSDVK696`，且严格深度验签通过。当前版通过 Gatekeeper 的 Developer ID 评估。公开 appcast 的版本、构建号和下载地址与 5.80.9 实包一致。

同日，签名 Duo CLI 通过 Sparkle 完成 5.80.8（66675）→ 5.80.9（66681）原位升级。Team ID 保持一致，升级后整包深度严格验签通过，复查显示已是最新版。厂商实时 RSS 提取出 10 个发布版本，当前版有一条修复说明。
