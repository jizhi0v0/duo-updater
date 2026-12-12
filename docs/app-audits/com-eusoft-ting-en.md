# 每日英语听力

## 历史与实测

2026-12-12 Apple Silicon macOS 27.2 VM 检查[官网](https://www.eudic.net/v4/en/app/ting)的 [DMG](https://static.frdic.com/pkg/ting_en/ting_en.dmg?v=26.11.2)。26.11.2（26.11.2.0）为 universal，Team 为 `7L3ARZ2SN3`，严格验签及公证通过。ID 为 `com.eusoft.ting.en`，不同于欧路词典。channel-verify 通过 Electron 检测，显示最新。

## 更新检测与一键安装

包内 app-update.yml 使用 [generic 源](https://static.frdic.com/pkg/ting_en/latest-mac.yml)，默认 latest。正式版在清单中提供 ZIP、DMG 和 SHA-512，生产路径选择 ZIP。旧清单的 DMG URL 指向与现在同名的文件，返回大小已与旧清单不符，未取得可验证的旧版，未实测跨版安装。商店版由商店更新。

## Changelog

直接请求未带参数的清单曾得到 26.9.1。与 Electron 版本检测一样，每次请求带上新的 noCache 参数，取清单自己的版本与日期，保留 releaseNotes 的「近期更新」小节。实测 26.11.2 共 13 条。夜扫可直接解析清单，不依赖本机安装。

## 夜扫覆盖

整包检查 `install:electron:com.eusoft.ting.en:stable` 解析清单并验证签名 ZIP，日志为 `changelog:com.eusoft.ting.en:-`。

## 归档缓存复核

2026-12-12 VM 直接使用 26.11.2 清单里的 ZIP 地址时，CDN 返回 11 月的 347906931 字节旧包，清单声明 346247435 字节。SHA-512 校验拒绝了该文件。DMG 的 SHA-512 与清单一致。对这个产品的 ZIP 保留原有 v 参数，另加按版本固定的 noCache 参数，请求同一原站的新缓存项。继续核对清单的 SHA-512，校验失败不安装。
