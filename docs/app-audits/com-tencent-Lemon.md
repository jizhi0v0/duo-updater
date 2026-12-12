# 腾讯柠檬清理完整版

## 更新检测

[官网](https://lemon.qq.com/) 的完整版使用 `com.tencent.Lemon`。[公开清单](https://lemon.guanjia.qq.com/latest/package?version=newTag) 中的 latest.downloadurl 同时给出正式版本和完整 DMG 地址。只匹配主下载项，排除旧的 channelPkgs 分发包及 logs 里的历史版本。商店版沿用 App Store 路径。

## 历史与实测

2026-12-12 Apple Silicon macOS 27.2 VM 核对 5.3.9（1057）和 5.3.10（1060）。两个官网 DMG 中的应用均由 Team `88L2Q4487U` 签名，严格验签及公证通过。包内未声明 SUFeedURL。接入前 5.3.10 无来源，接入后 channel-verify 对 5.3.9 报 Vendor 更新至 5.3.10，对 5.3.10 报最新。

## 一键安装

主下载项为整包，未提供差分地址。两个版本均内嵌 LemonUpdate 和登录项 LemonMonitor，和主程序一起分发。未验证预先下载的更新文件可供复用。

## Changelog

读取 logs 的版本、日期和 versionInfo，按厂商的 `---br---` 分段。实测 6 个版本，最新 5.3.10 显示一条修复记录。

## 夜扫覆盖

`vendor:com.tencent.Lemon:stable`、`changelog:com.tencent.Lemon:-` 和 `install:vendor:com.tencent.Lemon:stable` 分别检查版本、日志和完整安装包。

VM 的签名 Release CLI 在关闭和运行两种状态下均完成 5.3.9 → 5.3.10 的整包替换，严格验签及公证通过，备份可见。运行中执行 duo restart 时主进程没有窗口并保持驻留，Duo 未强退。退出旧进程后重新启动新版，复检已是最新。
