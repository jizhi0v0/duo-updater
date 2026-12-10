# SimpleMind Pro for Mac

## 基本信息

官网直装版使用 `com.modelmakertools.simplemindosx`，Developer ID Team `9ASVDPW24N`。厂商发布通用 DMG，当前正式版要求 macOS 12.0。官网授权信息与下载包分开，更新已有拷贝沿用本地授权。

## 覆盖清单

| 副本 | 更新检测 | 一键安装 | 结构化日志 |
|---|---|---|---|
| 官网正式版 2.x | 官网完整版本下载页，按包内构建号对比 | 官方公证通用 DMG | 厂商 Mac 逐版日志 |
| 官网 1.x | 1.x 适用同一官网规则。厂商说明 2.0 是旧客户的免费更新 | 同一 Bundle ID、Team ID、严格签名及平台兼容检查 | 2.x 更新说明 |
| 官网试用版 `com.modelmakertools.simplemind-osx-trial` | DuoUpdater 显示未知 | 由厂商试用页提供独立 DMG，手动下载 | DuoUpdater 无结构化日志 |
| App Store 付费 `com.modelmakertools.simplemindmacpro`、免费或内购 `com.modelmakertools.simplemindmacstd` | App Store | App Store | App Store 发布说明 |

Homebrew 的 `simplemind` cask 安装官网 DMG，登记 `auto_updates`。Duo 按现有 cask 所有权逻辑处理 cask 管理的副本。厂商公开站点只列完整正式包及旧版归档，试用版使用另一套包和 ID。未观察到独立公开预发行轨。

## 更新检测与安装

[官网下载页](https://simplemind.eu/download/full-edition/simplemind-pro-mac/) 的当前完整版本块给出版本、构建号、最低 macOS 和完整 DMG。配方要求下载文件名的完整版本和构建号均与相邻标签一致。短版本采用标签中的三段版本，比较值由前两段和构建号构成，对应签名包的 `CFBundleVersion`。这能发现短版本未变的重打包。旧系统归档与注释中的链接不参与当前包选择。[厂商发行需知](https://simplemind.eu/support/installing-simplemind-for-mac/) 描述的安装操作是退出并替换 `.app`。

真实 2.x 包的原生检查从 [厂商 XML](https://modelmakertools.com/simplemind/appdata/smpmac1-versions.xml) 读取最新构建。XML 缺少短版本的补丁段和安装地址。实查包包含 Quick Look 扩展，应用内未见独立更新安装程序或驻留下载更新的 helper。

## Changelog

[厂商 Mac 日志](https://simplemind.eu/support/new-features/mac/) 用带日期的标题分隔真实发行条目，配方保留各版本的说明、条目内粗体标签及厂商提供的日期。外层大版本标题用于划定条目边界。2.10.2 是官网历史包，厂商页面未为它单列发布说明。

## 夜扫覆盖

同一注册表自动枚举 `vendor:com.modelmakertools.simplemindosx:stable` 作为版本源与完整安装包检查目标。`changelog:com.modelmakertools.simplemindosx:-` 检查 Mac 逐版日志。运行 `duo verify --only com.modelmakertools.simplemindosx` 与 `duo verify-install --only com.modelmakertools.simplemindosx`。2026-12-10 VM 的版本、日志、日志覆盖和完整安装包检查均通过。DMG 为 17,975,808 字节，通用架构和签名身份符合预期。厂商单独提供 30 天试用版，试用版有独立下载页、包名和 Bundle ID。此处的规则及夜扫目标覆盖官网完整授权版。

## 历史与实测

2026-12-10 直接检查厂商的 2.7.0、2.10.2 与 2.10.3 完整版。各包的构建号分别为 `2.7.3117`、`2.10.3416` 和 `2.10.3430`，同一签名 Team，严格签名及 Gatekeeper 公证均通过。2.7.0 使用与当前版相同的 Bundle ID，兼容 macOS 10.13 起，支持 Apple Silicon。

[厂商 2.0 发布公告](https://simplemind.eu/blog/6749-2/) 说明 2.0 对全部已有客户免费。[2022 年 Homebrew cask](https://github.com/Homebrew/homebrew-cask/blob/cbaad008add1880cbf0e67c6373108058d27ac80/Casks/simplemind.rb) 记录的 1.32.1 厂商包已退役，原主机跳到 HTML，原始路径返回 404。本轮取得的最早直接版实包是 2.7.0，1.x 换包实测待有可复验的合法归档。

2026-12-10 在 Apple Silicon macOS 27.2 VM 使用签名 Release CLI。2.7.0 和 2.10.2 关闭时均原地升级到 2.10.3，2.10.2 运行时也成功换包。运行中的副本有活动窗口，`duo restart` 保留了旧进程，退出测试副本后可启动新版。三个结果均显示已是最新版，严格签名、Team ID 和公证检查通过。官网日志解析出 15 个版本条目，2.10.3 有一条兼容性说明。

[付费版](https://apps.apple.com/us/app/simplemind-pro/id434808346) 和 [免费或内购版](https://apps.apple.com/us/app/simplemind-mind-mapping/id439654198) 的身份通过 Apple 公开产品元数据分别核对。2.10.3 试用 DMG 的独立标识从包内核对。
