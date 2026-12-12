# Medis

> 2026-12-12 · S · [官网](https://getmedis.com/)正式版

## 分发与更新

[旧版 2.15.1](<https://api.getmedis.com/medis/medis-2.15.1.zip>) 与 [新版 2.16.1](<https://api.getmedis.com/medis/medis-2.16.1.zip>) 使用相同的 Bundle ID `li.zihua.medis2`、Team `35DFNA47LC` 和 [Sparkle appcast](https://api.getmedis.com/medis/sparkle)。公开 feed 没有独立的测试频道标签。两包均为 Universal，最低 macOS 12。旧包只声明 feed，没有 SUPublicEDKey。新版添加了 EdDSA 公钥，不能把它当作旧包的信任锚。

[初代 Medis 0.5.0](https://github.com/luin/medis/releases/tag/v0.5.0) 的 x64 ZIP 使用 `li.zihua.medis`。虚拟机解包检查确认没有代码签名和 Sparkle feed，生产来源链返回 unknown。[厂商说明](https://github.com/luin/medis#readme)将 Medis 2 作为独立重写的产品发布，提供官网和 App Store 的手动下载入口。旧包没有可延续的签名 Team，不能通过 Bundle ID 迁移自动替换，两个夜扫目标只覆盖官网 Medis 2。

## 实测

Apple Silicon macOS 27.2 虚拟机中两个包都通过严格代码签名和 Gatekeeper 公证检查。`channel-verify` 通过 Sparkle 将 2.15.1（3127）识别为可升级至 2.16.1（3137），并判断新包已是最新。

Sparkle 内嵌列表提供 2.16.1 的三条结构化日志。2.15.1 只有一段正文，未形成结构化条目。

## 一键安装

在虚拟机中对旧包执行 `duo install li.zihua.medis2 --yes`，成功原位升级。旧包没有 EdDSA 公钥，升级时依赖应用签名与 Team 校验。升级后通过严格代码签名检查，Team 不变，重新检测已是最新。

## 夜扫覆盖

`sparkle:li.zihua.medis2:stable` 登记新版实包声明的正式版 feed 与 EdDSA 公钥。另以 `sparkle:li.zihua.medis2:stable:legacy-no-key` 检查旧版无公钥路径的安装包身份。

`duo verify-install --full --only li.zihua.medis2` 首次核验通过，新版完整归档签名与登记公钥匹配。
