# Scapple

> 2026-12-08 · S+C · 官网直装

## 正式版

- 官网 1.5.4（15557）和 1.5.5（16427）都是 `com.literatureandlatte.scapple`，Team `W4QTL7X778`。两版的包内 [Sparkle appcast](https://www.literatureandlatte.com/updates/mac-scapple/scapple.xml) 相同，提供分版本完整 ZIP。
- Duo 解析 Sparkle 清单指向的单版日志，在原生面板保留发布日期、说明段落和分节。
- Mac App Store 购买副本按 [厂商说明](https://www.literatureandlatte.com/scapple/faqs) 由商店分发更新。本次实包验收范围为官网直装。
- 厂商将未来的 Scapple 2 列为单独付费升级，现有实包使用的清单位于 `mac-scapple` 路径。本次仅核对该 feed 中的 1.x 正式版。

## 历史与实测

2026-12-08 在官网 1.5.4 真包复现：生产链从包内 appcast 检出 1.5.5，日志面板只显示单版网页。

VM 直连测试时，官网总日志返回 HTTP 403 和浏览器验证。清单指向的 1.5.4、1.5.5 单版日志均返回 HTTP 200。
