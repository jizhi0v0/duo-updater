# RewriteBar

> 2026-12-12 · S · [官网](https://rewritebar.com/)正式版

## 分发与更新

[旧版 2.38.2](<https://rewritebar.com/download/v2.38.2.zip>) 与 [新版 2.39.0](<https://rewritebar.com/download/v2.39.0.zip>) 使用相同的 Bundle ID `com.m91michel.rewritebar`、Team `82PCRZSDML` 和 [Sparkle appcast](https://rewritebar.com/app/appcast.xml)。公开 feed 没有独立的测试频道标签。两包均为 Universal，最低 macOS 13。

## 历史与实测

Apple Silicon macOS 27.2 虚拟机中两个包都通过严格代码签名和 Gatekeeper 公证检查。`channel-verify` 通过 Sparkle 将 2.38.2（127）识别为可升级至 2.39.0（128），并判断新包已是最新。

通用解析将发行说明中的 h3 小标题当作普通条目。按 appcast 的 item 读取标题、发布日期和内嵌列表，保留 h3 分组。2.39.0 声明五个差分包。

## 一键安装

在虚拟机中对旧包执行 `duo install com.m91michel.rewritebar --yes`，成功原位升级。更新时核验了 Sparkle 归档签名。升级后通过严格代码签名检查，Team 不变，重新检测已是最新。

## 夜扫覆盖

`sparkle:com.m91michel.rewritebar:stable` 登记新版实包声明的正式版 feed 与 EdDSA 公钥。

`duo verify-install --full --only com.m91michel.rewritebar` 首次核验通过，新版完整归档签名与登记公钥匹配。

`duo verify --changelog --only com.m91michel.rewritebar` 通过，`changelog:com.m91michel.rewritebar:-` 解析到 3 个版本。
