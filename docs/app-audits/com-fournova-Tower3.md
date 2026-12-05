# Tower

## 基本信息

- 官网订阅产品使用 `com.fournova.Tower3`。已检查 3.0.0/152、18.0/564、18.5/568 的官方下载 ZIP。三个包的 Team ID 均为 `UN97WY764J`，且 `SUFeedURL` 均为字面值 `NULL`。
- 18.0 与 18.5 是 universal，最低系统均为 macOS 14。Homebrew `tower` cask 分发相同的官网正式包，Homebrew 管理的副本使用现有包管理器规则。
- Tower 1/2 是早期独立授权产品。Tower 2 的真实 2.6.7/362 Intel 包是 `com.fournova.Tower2`，独立 Stable、Beta feed 均停在 2019 年的 362。Tower 1 的旧版页面及预期 appcast 未提供可验证包。订阅产品的规则只匹配 `com.fournova.Tower3`，不会迁移旧授权副本。 [厂商旧版授权说明](https://www.git-tower.com/help/guides/faq-and-tips/faq/download-old-versions/mac) · [Tower 2 的独立 appcast 说明](https://www.git-tower.com/help/guides/faq-and-tips/faq/appcast-url/mac)

## 覆盖矩阵

| 官网订阅副本 | 检测 | 一键安装 | 结构化日志 |
|---|---|---|---|
| Stable | 厂商正式 appcast | ZIP，校验签名、Team ID、bundle ID 及目标 build | 正式版逐 build 历史 |
| Beta | 显式选择后的厂商 Beta appcast | 同上，取 Beta appcast 的整包 | Beta 逐 build 历史 |
| Alpha / Development | 厂商 token 轨道 | 使用 Tower 内置更新 | 厂商 token 轨道 |

## 发行轨道与检测

Tower 由应用代码补全 `SUFeedURL` 占位符。DuoUpdater 对带该占位符的订阅副本读取 `com.fournova.Tower3` domain 中的 `GTUserDefaultsUpdatesReleaseChannel`。`stable` 或缺省使用正式 appcast，`beta` 使用 Beta appcast。未知值进入未判定，避免把预览或 token 轨道切回公开版。未来副本声明真实 feed 时保留其声明。 [厂商 Beta 设置](https://www.git-tower.com/beta)

- Stable：`https://updates.fournova.com/updates/tower3-mac/stable`
- Beta：`https://updates.fournova.com/updates/tower3-mac/beta`

两个 feed 各自发布最新 build。Beta build 可以晋升为正式发布，两轨可以暂时提供完全相同的 ZIP。3.0.0/152 的 Intel 实包已经使用相同的 bundle ID、占位符、更新域名及轨道偏好键，覆盖从订阅产品的初版起。实际可安装性仍取决于系统、归档和签名检查。

## 一键安装

两个已测轨道均提供完整 ZIP。已测包不带 `SUPublicEDKey`，appcast 未发布 `sparkle:edSignature` 或 delta。DuoUpdater 继承 Sparkle 下载器的严格开发者签名和同 Team 校验，额外要求解包应用的 bundle ID 及目标 build 与所选发布一致。当前包为 18.5/568。应用内 `gittower` 由同一路径下的 `Contents/Helpers/gittower` 提供，Tower 18 集成设置可把 CLI 安装为指向该文件的链接。 [厂商 CLI 说明](https://www.git-tower.com/help/guides/integration/cli-tool/mac)

## Changelog

分别读取 [Stable 历史](https://www.git-tower.com/updates/tower3-mac/stable/releases) 和 [Beta 历史](https://www.git-tower.com/updates/tower3-mac/beta/releases)。标题保留 build，同名版本的多个 Beta build 可分别展开。保留 New、Improved、Fixed 等分节。

## 夜扫覆盖

- Feed 路由由 `ChannelBinding.feedVerificationCases` 枚举，由 `duo verify --only tower3` 检查。两轨的 Changelog recipe 同时加入实时日志验证。
- 夜扫整包目标为 `sparkle:com.fournova.Tower3:stable`、`sparkle:com.fournova.Tower3:beta`，可通过 `duo verify-install --only tower3` 复验。Developer ID 和 bundle 身份可检查，EdDSA 没有可用的公钥和签名。
- Alpha / Development 的 token 轨道及独立授权的 Tower 2 归档 feed 记录在 `AuditedUpdateFeeds.uncoveredTracks`。包内发布轨管理代码和对应访问 token 偏好证实这些轨道独立于公开选项，留给 Tower 自己处理。Tower 2 的独立 feed 已停止发布新版本。

## 历史与实测

- 2026-12-05：取得官方 18.0/564 和 18.5/568 的 universal ZIP，两个 `.app` 均通过严格签名及 Gatekeeper 公证检查。实查 Stable 与 Beta 当前都提供 18.5/568，Stable 历史最新 21 条（3 个标题），Beta 最新 7 条（2 个标题）。
- Apple Silicon macOS 27.2 VM 中，运行着的 18.0/564 经 Duo 一键安装 18.5/568。换包后正式轨显示已是最新，重开应用启动了新进程，指向包内 `gittower` 的测试链接仍指向通过签名校验的可执行文件。Beta 使用 VM 内临时设置的厂商轨道偏好验证，两个轨道的在线检查和完整 ZIP 检查均通过。
