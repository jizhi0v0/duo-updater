# 每日英语听力

## 历史与实测

2026-12-12 Apple Silicon macOS 27.2 VM 检查[官网](https://www.eudic.net/v4/en/app/ting)的 [DMG](https://static.frdic.com/pkg/ting_en/ting_en.dmg?v=26.11.2)。26.11.2（26.11.2.0）为 universal，Team 为 `7L3ARZ2SN3`，严格验签及公证通过。ID 为 `com.eusoft.ting.en`，不同于欧路词典。channel-verify 通过 Electron 检测，显示最新。

## 更新检测与一键安装

包内 app-update.yml 使用 [generic 源](https://static.frdic.com/pkg/ting_en/latest-mac.yml)，默认 latest。正式版在清单中提供 ZIP、DMG 和 SHA-512，生产路径选择 ZIP。旧清单的 DMG URL 指向与现在同名的文件，返回大小已与旧清单不符，未取得可验证的旧版，未实测跨版安装。商店版由商店更新。

## Changelog

直接请求未带参数的清单曾得到 26.9.1。与 Electron 版本检测一样，每次请求带上新的 noCache 参数，取清单自己的版本与日期，保留 releaseNotes 的「近期更新」小节。实测 26.11.2 共 13 条。夜扫可直接解析清单，不依赖本机安装。

## 夜扫覆盖

整包检查 `install:electron:com.eusoft.ting.en:stable` 解析清单并验证签名 ZIP，日志为 `changelog:com.eusoft.ting.en:-`。
