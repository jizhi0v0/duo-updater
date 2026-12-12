# 同花顺 Mac 版

## 更新检测

[产品页](https://download.10jqka.com.cn/ths/mac/) 标为 V5.5.0。Mac 下载按钮指向 [113 号下载](https://download.10jqka.com.cn/index/download/id/113/)，302 Location 的 ThsMac 文件名给出版本和完整 DMG 地址。只接受此产品的 HTTPS 路径。使用短版本比较，不能把 7.0.64 当作新版。商店副本仍由商店更新。

## 历史与实测

2026-12-12 Apple Silicon macOS 27.2 VM 核验官方 [5.4.0](https://sp.thsi.cn/staticS3/mobileweb-upload-static-server.file/app_6/downloadcenter/ThsMac5.4.0.dmg)（构建 7.0.63）和 [5.5.0](https://sp.thsi.cn/staticS3/mobileweb-upload-static-server.file/app_6/downloadcenter/ThsMac5.5.0.dmg)（7.0.64）。两版均为 universal，ID 为 `cn.com.10jqka.macstock`，Team 为 `74EG3R33SN`，严格验签及公证通过。接入前均无来源，channel-verify 现对旧包提示 5.5.0，新包显示最新。

## Changelog

产品下载页提供功能介绍和当前版本，未找到带版本的变更列表。面板暂无日志。

## 一键安装与夜扫

使用重定向返回的完整 DMG，未见差分。夜扫为 `vendor:cn.com.10jqka.macstock:stable` 和 `install:vendor:cn.com.10jqka.macstock:stable`。

VM 使用签名 Release CLI 分别在应用关闭与运行时从 5.4.0 原位升级至 5.5.0，备份、验签、公证和复检均通过。运行轮重启成功。
