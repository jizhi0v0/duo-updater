# Easydict

官网 GitHub Releases 的 app 为 `com.izual.Easydict`，Team `45Z6V4YD5U`，已验证的官网包是 universal 和 macOS 13+。同一 Sparkle feed 提供正式版与标记 `beta` 的预发布版，并内嵌分版本日志。Homebrew 安装按通用来源归属处理。 [项目与发行说明](https://github.com/tisfeng/Easydict) · [appcast](https://raw.githubusercontent.com/tisfeng/Easydict/main/appcast.xml)

Duo 读取 Easydict 的「包括 Beta 版本」开关，沿用 Sparkle 的默认频道及 Beta 标签规则。`easydict` cask 上的副本也可跟随这个开关，用户可为该副本明确选择仅使用 Homebrew。 [官方 Sparkle 委托](https://github.com/tisfeng/Easydict/blob/2.28.0/Easydict/Swift/Utility/GlobalContext.swift)

## 夜扫覆盖

`install:sparkle:com.izual.Easydict:stable` 与 `install:sparkle:com.izual.Easydict:beta` 复用包内 appcast 和 EdDSA 公钥。

## VM 验证

2026-12-08，VM 内 2.26.0（69）由 Sparkle 检出正式版 2.27.0（70），2.27.0 未收到 Beta 提示，手动取得的 2.28.0（71）匹配 Beta 条目。两轨均呈现结构化日志。三份样本严格验签、公证通过。厂商随后向两轨发布了 2.28.1，VM 上两轨的 `verify-install --full` 都通过，签名版 Duo CLI 将正式版原位升级到 2.28.1 后复查为已是最新。同一 2.28.1 副本在 VM 切换开关后，Duo 分别识别为 stable 和 beta。
