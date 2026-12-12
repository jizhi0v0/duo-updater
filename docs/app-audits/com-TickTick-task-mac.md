# 滴答清单 / TickTick

## 实包验证

2026-12-12 Apple Silicon macOS 27.2 VM 核对[滴答清单直装版](https://dida365.com/static/getApp/download?type=mac) 8.2.70（930）及[厂商旧包](https://download.ticktick.app/download/mac/TickTick_8.2.60_927.dmg) 8.2.60（927）。两者均为 `com.TickTick.task.mac`、Team `75TY9UT8AY` 的 universal 应用，严格验签和 Gatekeeper 通过。商店副本继续用商店。

## 更新检测与一键安装

两版声明同一 [Sparkle 源](https://pull.ticktick.com/mac/release_note/mac_appcast.xml) 及 EdDSA 公钥。VM 中 channel-verify 对旧包报 8.2.70，新版显示最新。当前清单仅一版，完整 DMG，无差分。

## Changelog

保留 Sparkle 内联日志。清单分别提供中英文 description 和反馈链接，固定抽取一种会覆盖应用的语言选择。

## 夜扫覆盖

整包检查 `install:sparkle:com.TickTick.task.mac:stable` 解析清单并验证归档，公钥取自应用。

VM 使用签名 Release CLI 在关闭与运行时分别升级 8.2.60 至 8.2.70。备份、签名、公证和最新状态均通过，运行轮重启成功。
