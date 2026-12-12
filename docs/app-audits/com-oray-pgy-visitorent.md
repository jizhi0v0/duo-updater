# 贝锐蒲公英客户端

2026-12-12 在 Apple Silicon macOS 27.2 VM 核对官方下载版。Bundle ID `com.oray.pgy.visitorent`，Team `ZBNMDRTU32`，PKG 内为通用版 PgyVisitor_download.app。

## 更新检测与覆盖

官方下载站为 Mac 企业访问端使用软件键 PGY_ENT_VISITOR_MAC_LOCAL。查询公开接口 client-webapi.oray.com，x64=1、channel=0，按 versionno 比较短版本。两轨文件名、Bundle ID、签名团队相同，短版本和构建号均不含 Beta 标识。

| 官网入口 | 应用内 config.txt | versiontype | 实测短版本和构建号 | 最低系统 |
|---|---|---|---|---|
| [稳定版](https://pgy.oray.com/download/) | is_beta=false | stable | 6.15.8 / 6.15.8.281201 | 10.15，官网要求 11 |
| [Beta](https://pgy.oray.com/download/beta) | is_beta=true | develop | 6.17.1 / 6.17.1.592313 | 11 |

按每份应用的 Contents/Resources/config.txt 选择对应端点。缺失、标记矛盾或读取失败时不猜测。安装脚本还列出贝锐蒲公英、贝锐蒲公英企业版和蒲公英企业版三个历史路径。这些名称不参与渠道判断，旧包缺少标记时无法自动选轨。游戏版使用独立的 PGY_FLUTTER_MAC，未合并到企业访问端。商店版未测试。

## Changelog

使用对应接口顶层 versionno 和 memo，取 updatedate 日期。向日葵采用的 logs 解析将首项视为版本号，蒲公英的首项是实际更新说明，因此单独解码。

## 一键安装

仅检测，手动入口跟随渠道。公开整包的 sha256 字段为空，两个包的 MD5 与官网响应一致，pkgutil 均确认开发者签名和公证。安装脚本会退出插件、卸载并重新注册系统服务，查找多个历史路径中的 VPN 核心。无法保证只影响被选中的副本，本次不自动安装。VM 只展开 PKG 核对签名与更新检测，不运行脚本、不变更网络服务。公开接口未列差分包，客户端差分能力和本地缓存停放未验证。

## 夜扫覆盖

`duo verify --vendor --changelog --only com.oray.pgy.visitorent` 覆盖 stable 与 beta 的版本探测和说明。没有自动安装路线，安装夜扫不枚举这两个 PKG。

VM 的两条版本探测和两条日志夜扫全部通过。channel-verify 分别识别稳定版、Beta 为最新，显示 6.15.8 的 4 条和 6.17.1 的 2 条说明。
