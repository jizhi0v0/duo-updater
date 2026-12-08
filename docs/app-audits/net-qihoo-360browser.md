# 360 极速浏览器 Pro

## 覆盖

官网 Pro 版使用 `net.qihoo.360browser`。Duo 只为现有 16.x 官网副本检测官网下载页的 Apple 芯片版本，更新操作打开官网下载页。Intel Flash 版 14.x 共用 Bundle ID，保留原发行渠道。中国区 App Store 版使用独立的 `com.qihoo.litebrowserx`，由商店更新。

官网 PKG 的安装脚本尝试写入用户相机和麦克风的 TCC 数据库并启动浏览器。当前只接入检测。社区的历史版本帖说明了 Flash 版的区别，未核实到当前版的逐项日志。

[官网下载](https://browser.360.cn/ee/mac/index.html) · [历史版本](https://bbs.360.cn/archiver/tid-16137391.html) · [App Store](https://apps.apple.com/cn/app/id1640653865)

## 历史与实测

2026-12-08，Apple Silicon VM 展开 16.0.1098.0 和 14.5.1070.0 的官网 PKG。两包签名 Team 为 `WS299J65H4`，载荷应用均通过严格签名。16.x 载荷为 arm64，14.x 为 Intel。16.x 签名 PKG 通过 Gatekeeper。对两份载荷分别运行签名版 Duo，16.0.1098.0 命中 Vendor 并判为最新，14.5.1070.0 保持无来源应答。

## 夜扫覆盖

`duo verify` 枚举 `vendor:net.qihoo.360browser:stable`。检测规则解析 Apple 芯片下载链接。当前只做检测，安装包夜扫无此目标。
