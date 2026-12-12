# Core Tunnel

> 2026-12-12 · S · [官网](https://codinn.com/tunnel/)正式版

## 分发与更新

[旧版 5.2.1](<https://codinn.com/update/tunnel/Core%20Tunnel-5.2.1%20(4957).zip>) 与 [新版 5.2.2](<https://codinn.com/update/tunnel/Core%20Tunnel-5.2.2%20(5011).zip>) 使用相同的 Bundle ID `io.coressh.tunnel-direct`、Team `E78WKS7W4U` 和 [Sparkle appcast](https://codinn.com/update/tunnel/appcast.xml)。公开 feed 没有独立的测试频道标签。Mac App Store 另有[商店版](https://apps.apple.com/us/app/id1354318707)。官网两包均为 Universal，最低 macOS 15，feed 还列有支持 macOS 12 的 3.10.x。

## 历史与实测

Apple Silicon macOS 27.2 虚拟机中两个包都通过严格代码签名和 Gatekeeper 公证检查。`channel-verify` 通过 Sparkle 将 5.2.1（4957）识别为可升级至 5.2.2（5011），并判断新包已是最新。

日志页的一级标题只给大版本，二级标题才包含本次发布的版本和日期。按当前 appcast 选中的中英文页面解析正文与列表。5.2.2 有五个差分包。

## 一键安装

在虚拟机中对旧包执行 `duo install io.coressh.tunnel-direct --yes`，成功原位升级。更新时核验了 Sparkle 归档签名。升级后通过严格代码签名检查，Team 不变，重新检测已是最新。

## 夜扫覆盖

`sparkle:io.coressh.tunnel-direct:stable` 登记新版实包声明的正式版 feed 与 EdDSA 公钥。

`duo verify-install --full --only io.coressh.tunnel-direct` 首次核验通过，新版完整归档签名与登记公钥匹配。

`duo verify --changelog --only io.coressh.tunnel-direct` 通过，`changelog:io.coressh.tunnel-direct:-` 解析到 1 个版本。
