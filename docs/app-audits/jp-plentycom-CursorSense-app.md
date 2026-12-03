# CursorSense

## 覆盖

官网正式版使用 `jp.plentycom.CursorSense.app`，Team `UHEB36849R`。当前应用版从 Plentycom 下载页读取版本、版本化 DMG 和历史记录。对比不带修订号的 `CFBundleVersion`，安装前核对签名包内的构建号。官网注明 2.4 起改为独立应用，更早的偏好设置面板没有由本规则迁移。

[下载与更新历史](https://plentycom.jp/en/cursorsense/download.php)

## 历史与实测

2026-12-03 在 Apple Silicon macOS 27.3 检查 2.4.3、2.5、2.5.1 直装 universal DMG。三包的 bundle ID、Team 相同，严格签名和 Gatekeeper 公证通过。2.5.1 的两个版本字段分别为 `2.5.1(2F1B)` 和 `2.5.1`。应用内有 CursorSense Manager 登录项。

## 夜扫覆盖

VendorProbe、结构化日志和安装包均由配方注册自动枚举。安装目标为 `install:vendor:jp.plentycom.CursorSense.app:stable`。
