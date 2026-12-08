# SmartGit

## 覆盖范围

官网 ARM64 包使用 `com.syntevo.smartgit`，Developer ID Team 为 `PHMY45PTNW`。
含 Git 与无 Git 包共用 ID、Team 及版本。Homebrew 管理副本继续由 Homebrew 应答。

| 官网副本 | 检测 | 一键 | 结构化日志 |
|---|---|---|---|
| 26.2 正式版，含 Git | 同系列正式补丁 | 标准 ARM64 DMG | 正式版逐版日志 |
| 26.2 正式版，无 Git | 同系列正式补丁 | 厂商更新器或手动下载同版型 | 同上 |
| 26.2 GA 之前的预览及 RC、其他系列 | 厂商更新途径 | 厂商更新途径 | 此配方只读取 26.2 正式日志 |

26.2.027 是第一版 GA。永久授权包括有效期内发布的系列及其修正更新。
官网规则只比较同系列正式补丁，正式下载页换到另一系列时停止匹配。

## 检测与安装

检测读官网下载页的标准 ARM64 卡片。一键要求该卡片的 SHA-256，并校验
下载摘要、原厂签名、bundle ID 和已签名包内短版本。官网副本的
`Contents/Resources/git/bin/git` 用于辨识含 Git 版型。

[官方下载](https://www.smartgit.dev/download/) ·
[26.2 发布日志](https://www.smartgit.dev/changelogs/changelog-26.2.txt) ·
[授权规则](https://www.smartgit.dev/pricing/)

## 夜扫覆盖

`duo verify` 枚举 `vendor:com.syntevo.smartgit:stable` 和
`changelog:com.syntevo.smartgit:-:26.2.027-26.3`。`verify-install` 枚举标准 ARM64 DMG，检查包内是否仍有 Git。

## 历史与实测

2026-12-08，Apple Silicon macOS 27.2 VM 核对了 26.2.027（262027）和 26.2.029（262029）
的标准 DMG 及 26.2.029 无 Git DMG。标准包通过严格签名与 Gatekeeper 公证检查，
新版标准包 SHA-256 与官网一致。三包共用 ID 和 Team，标准包内置 Git。
