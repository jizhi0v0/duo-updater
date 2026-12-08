# 爱奇艺

## 覆盖

官网与商店副本均为 `com.iqiyi.player`。官网规则使用下载页面调用的 Mac API 和其中的 macOS 安装包条目，商店副本由 App Store 管理。官网同次响应把更新日志放在独立的 Mac 主下载区块。静态页标题可能随商店版本变化。官网下载使用同一 DMG 地址发布多次版本，版本取自 API。

[官网下载](https://www.iqiyi.com/appstore.html) · [Mac 下载 API](https://mesh.if.iqiyi.com/update/download/page?cid=web-0-0&platform=pc&sys=macos) · [App Store](https://apps.apple.com/cn/app/id1012296988)

## 历史与实测

2026-12-08，网站 API 和官网实包均为 17.11.1，构建号为 20261118165700。universal 应用通过 VM 的严格签名和 Gatekeeper 检查，Team 为 `4TWFBYM83P`。同日商店目录版本为 17.11.5。缺少 `cid` 的 API 请求返回参数错误。复测匿名网页 `cid` 值时得到同一个安装包与版本。

签名版 Duo 在 VM 将 17.10.0 原位更新为 17.11.1，复检判为最新。旧样本来自第三方历史归档，安装测试前核对了 Apple 公证、Bundle ID 和与官网下载包一致的 Team。

## 夜扫覆盖

`duo verify` 枚举 `vendor:com.iqiyi.player:stable`。Apple Silicon VM 的 `verify-install --full` 通过，检测了官网 17.11.1 DMG。
