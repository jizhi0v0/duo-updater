# Scapple

> 2026-12-08 · S+C · 官网直装

## 正式版

- 官网 1.5.4（15557）和 1.5.5（16427）都是 `com.literatureandlatte.scapple`，Team `W4QTL7X778`。两版的包内 [Sparkle appcast](https://www.literatureandlatte.com/updates/mac-scapple/scapple.xml) 相同，提供分版本完整 ZIP。
- Duo 解析 Sparkle 清单指向的单版日志，在原生面板保留发布日期、说明段落和分节。
- 官网 1.2 的包内 appcast 使用 HTTP，macOS App Transport Security 会在重定向前拒绝。Duo 将该确切地址改用厂商的同路径 HTTPS feed。1.3.1 和较新样本已声明 HTTPS。
- Mac App Store 购买副本按 [厂商说明](https://www.literatureandlatte.com/scapple/faqs) 由商店分发更新。本次实包验收范围为官网直装。
- 厂商将未来的 Scapple 2 列为单独付费升级，现有实包使用的清单位于 `mac-scapple` 路径。本次仅核对该 feed 中的 1.x 正式版。

## 夜扫覆盖

- 1.5.4 和 1.5.5 使用 `sparkle:com.literatureandlatte.scapple:stable`。官网 1.4.2 和 1.5.1 使用 [旧地址](https://www.literatureandlatte.com/downloads/scapple/scapple.xml)。1.5.1 对应 `sparkle:com.literatureandlatte.scapple:stable:legacy-feed`，使用相同的 EdDSA 公钥。
- 1.4.2 只声明旧式 DSA 公钥。对应的 `sparkle:com.literatureandlatte.scapple:stable:legacy-dsa` 也覆盖使用相同旧 feed、无 EdDSA 公钥的 1.2。该目标检查完整 ZIP 的应用身份和 Developer ID，沿用现有验证器对无 EdDSA 公钥副本的检查方式。`changelog:com.literatureandlatte.scapple:-` 检测单版日志解析。
- [第十五批 PR](https://github.com/jizhi0v0/duo-updater/pull/2389)记录真包和夜扫命令的验收结果。

## 历史与实测

2026-12-08 在官网 1.5.4 真包复现：生产链从包内 appcast 检出 1.5.5，日志面板只显示单版网页。

VM 直连测试时，官网总日志返回 HTTP 403 和浏览器验证。清单指向的 1.5.4、1.5.5 单版日志均返回 HTTP 200。

最终单版日志配方在 Apple Silicon macOS 27.2 VM 的生产来源链中保留 1.5.5 的 31 条说明及 4 个分节。签名 Release CLI 将关闭状态的官网 1.4.2 和 1.5.4 分别原地升级到 1.5.5，升级后均显示已是最新，严格签名和 Gatekeeper 公证检查通过。
