# 淘宝桌面版

## 覆盖

官网 Mac 版使用 `com.taobao.desktop`，中国区商店版使用 `com.taobao.pcdesktop`，两者各走自己的发行来源。官网的下载按钮根据页面数据中的 `lastedVersion` 和所选芯片拼出官方 DMG 地址。Duo 读取官网公开 Apple 芯片版的同一路径。官网列有部分版本文章，当前版 3.0.1 的日志尚未核实。

[官网下载](https://pc.taobao.com/) · [App Store](https://apps.apple.com/cn/app/id6747376970)

## 历史与实测

2026-12-08，官网 Apple 芯片 DMG 实包为 3.0.1，构建号也为 3.0.1，Team 为 `VJGTV94XY8`。应用通过 Apple Silicon VM 的严格签名和 Gatekeeper 检查。包声明的默认 Electron 清单在 VM 和宿主机均返回 HTTP 404。

签名版 Duo 在 VM 将官网 3.0.0 原位更新为 3.0.1，复检判为最新。

## 夜扫覆盖

`duo verify` 枚举 `vendor:com.taobao.desktop:stable`。Apple Silicon VM 的 `verify-install --full` 通过，检测了官网 3.0.1 arm64 DMG。
