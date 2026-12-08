# Scapple

> 2026-12-08 · S+C · 官网直装

## 正式版

- 官网 1.5.4（15557）和 1.5.5（16427）都是 `com.literatureandlatte.scapple`，Team `W4QTL7X778`。两版的包内 [Sparkle appcast](https://www.literatureandlatte.com/updates/mac-scapple/scapple.xml) 相同，提供分版本完整 ZIP。
- [官网 macOS 发布记录](https://www.literatureandlatte.com/scapple/release-notes?os=macOS) 提供逐版日期、标题和条目。Duo 解析官网记录，在原生面板显示各版本及分节。
- Mac App Store 购买副本按 [厂商说明](https://www.literatureandlatte.com/scapple/faqs) 由商店分发更新。本次实包验收范围为官网直装。
- 厂商将未来的 Scapple 2 列为单独付费升级，现有实包使用的清单位于 `mac-scapple` 路径。本次仅核对该 feed 中的 1.x 正式版。

## 历史与实测

2026-12-08 在官网 1.5.4 真包复现：生产链从包内 appcast 检出 1.5.5，日志面板只显示单版网页。

[第十五批 PR 的验收记录](https://github.com/jizhi0v0/duo-updater/pull/2389#real-machine-result-2026-12-08)包含最终面板和同一官网拷贝的升级结果。
