# 喜马拉雅

> 2026-12-12 · P · 官网 Mac 客户端正式版

## 渠道与来源

[官网](https://www.ximalaya.com/download)的 Mac 客户端按钮使用[渠道 99 的下载入口](https://www.ximalaya.com/down/lite/v2?client=mac&channelId=99)。只读首跳 Location，文件名参数提供产品版本，路径提供 DMG 的存储对象。入口未发布摘要。官网的直播工具另有独立按钮，不属于这里的听书客户端。未在官网找到 Mac 测试版入口。

官网分发域名 nativedl.pcdn.xmcdn.com 之后还会跳转到临时节点，实测节点 TLS 连接失败。使用同一对象在厂商 fdfs.xmcdn.com 上的 HTTPS 地址。两版 DMG 的 SHA-256 均与对应的 [Homebrew 4.0.14](https://github.com/Homebrew/homebrew-cask/blob/c374fb67b36c35cee56a851e4345759772b660f1/Casks/x/ximalaya.rb) 和 [4.0.15](https://github.com/Homebrew/homebrew-cask/blob/713b52bdc2b23db43757eb044150c402575aff92/Casks/x/ximalaya.rb) 记录一致。运行时只使用厂商来源，校验安装包身份和精确产品版本。

## 历史与实测

在 Apple Silicon macOS 27.2 虚拟机核对以下官网包。三者均为 `com.gemd.iting`，签名 Team 为 `AS4ANJJUVM`，严格签名与 Gatekeeper 公证均通过。

| 版本 | 构建号 | 架构 | 最低系统 |
| --- | --- | --- | --- |
| [1.2.21](https://s1.xmcdn.com/yx/ximalaya-pc-client/last/download/Ximalaya-1.2.21_1597310073.dmg) | 1597310073 | Intel | 10.10 |
| [4.0.14](https://fdfs.xmcdn.com/storages/be1d-audiofreehighqps/9A/7E/GAqhT9EONlx6ACAAAAS7RMEd.dmg) | 1784714393 | Universal | 10.11 |
| [4.0.15](https://fdfs.xmcdn.com/storages/6158-audiofreehighqps/ED/F5/GKwRIJIOgq4tACAAAATZS9cm.dmg) | 1789710648 | Universal | 10.11 |

三版均未声明 Sparkle。内置 app-update.yml 指向相同的 HTTP 目录，对应的 [HTTPS 清单](https://s1.xmcdn.com/yx/ximalaya-pc-client/last/download/latest-mac.yml) 仍是 2020 年的 1.2.21。官网当前重定向文件名带有 x64 字样，实包同时包含 arm64 与 x86_64。

## Changelog

内置清单的日志只涉及 1.2.21，官网入口未提供 Mac 4.x 对应日志。

    changelog pane  none — the pane says there are no release notes

## 夜扫覆盖

`duo verify --only com.gemd.iting --no-installed` 验证 `vendor:com.gemd.iting:stable` 返回 4.0.15。`duo verify-install --full --only com.gemd.iting` 首次核验通过，下载 161983381 字节，Bundle ID、Team、架构和产品版本均与人工核对相符。

## 一键安装

`channel-verify` 与 `duo check` 均通过 Vendor 找到 4.0.15。在虚拟机隔离目录内执行 `duo install com.gemd.iting --route vendor --yes`，4.0.14 原位升级至 4.0.15。严格代码签名检查通过，Team 保持不变，更新后复检为最新。Intel 版 1.2.21 同样成功原位升级至 Universal 4.0.15，严格代码签名通过，Team 一致，复检为最新。

[中国区 App Store](https://apps.apple.com/cn/app/id876336838) 中的同 ID 产品为移动端，查询时为 9.5.31。商店副本不走直装更新。
