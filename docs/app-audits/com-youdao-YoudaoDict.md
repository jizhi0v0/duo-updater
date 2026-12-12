# 网易有道翻译

## 实包验证

2026-12-12 Apple Silicon macOS 27.2 VM 核对 [官方直装 DMG](https://codown.youdao.com/cidian/download/MacDict.dmg)。11.3.30（1096）使用 `com.youdao.YoudaoDict` 和 Team `HUW3H8NBU9`，严格验签及 Gatekeeper 通过。与同厂的有道云笔记使用不同的更新协议和标识。

## 更新检测与一键安装

应用声明 [Sparkle 更新源](https://codown.youdao.com/cidian/download/updater/macdictAppcast.xml) 和 EdDSA 公钥。channel-verify 实测正式版 11.3.30 已是最新。清单只列一个版本，整包为固定地址的 DMG，未列差分或历史归档。未取得可复验的官方旧包，未实测原位升级。商店副本仍由商店更新。

## Changelog

当前条目未提供内联日志或日志链接。面板无内容。

## 夜扫覆盖

沿用包内更新路径，增加 `sparkle:com.youdao.YoudaoDict:stable` 及 `install:sparkle:com.youdao.YoudaoDict:stable`，公钥取自实包。
