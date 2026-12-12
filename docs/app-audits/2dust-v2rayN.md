# v2rayN

## 更新检测与渠道

[官方 GitHub 发布](https://github.com/2dust/v2rayN/releases) 同时发布正式版和预发布版。macOS 直装 DMG 使用 `2dust.v2rayN`。两轨都使用没有前缀的三段数字，无法单凭版本格式区分。查询安装版本的同名发布记录，按 prerelease 字段判轨。正式版用 latest，预发布版可继续跟进新预览，也可升级到后续正式版。无法证明轨道时保留正式版检测。

## 历史与实测

2026-12-12 Apple Silicon macOS 27.2 VM 核对 [7.25.4](https://github.com/2dust/v2rayN/releases/tag/7.25.4)、[7.25.6](https://github.com/2dust/v2rayN/releases/tag/7.25.6) 和 [8.0.4](https://github.com/2dust/v2rayN/releases/tag/8.0.4) 的 arm64 DMG。三份均没有 CFBundleVersion，最低系统为 13.6。接入前均无更新来源。channel-verify 对 7.25.4 提示 7.25.6，7.25.6 已是最新，8.0.4 使用 beta 历史并显示最新。未启动应用。

## Changelog

按发布记录区分正式与预览。VM 实测正式历史 15 个版本，7.25.6 有 11 条。预览历史包含转正版本，共 40 版，8.0.4 有 18 条。

## 安装

仅检测并链接到官方发行页。三个 DMG 的 SHA-256 都与 GitHub 发布值相同，但内部应用均没有 Team ID，严格验签时报签名要求的资源缺失，不能启用一键安装。另在 VM 核验 7.25.6、8.0.4 的 arm64 ZIP 及 8.0.4 AOT ZIP，均符合发布摘要。解压后为程序目录，均不含 .app，无法用于替换应用。

## 夜扫覆盖

版本检查为 `github:2dust/v2rayN:stable` 和 `github:2dust/v2rayN:beta`。日志为 `changelog:2dust.v2rayN:stable` 和 `changelog:2dust.v2rayN:beta`。无自动安装目标。
