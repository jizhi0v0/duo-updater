# TaskPaper 3

## 分发和更新渠道

| 副本 | 检测 | 一键升级 | 更新日志 |
| --- | --- | --- | --- |
| 官网正式版 `com.hogbaysoftware.TaskPaper3.direct` | 官网 appcast 的首条未标频道记录 | 同一条目的官方 DMG，已有安装链核对签名、Team ID 和 bundle ID | 官网当前发布说明及历史归档 |
| Homebrew `taskpaper` | cask 指向同一官网正式包，已有 Homebrew 源按实际托管状态处理 | 由现有安装来源决定 | 同一正式版发布记录 |
| 官网 Preview | 旧包使用 ` Preview` 版本后缀，3.10 Preview 由包内 appcast 对应的构建标记频道 | 声明 appcast 的包走现有 Sparkle 路径 | 新包使用 appcast 给出的发布说明，正式版网页解析不接管 |
| Mac App Store `com.hogbaysoftware.TaskPaper3` | 现有 App Store 源 | 现有 App Store 路径 | App Store 版本历史 |
| Setapp | 网站列出的另一发行入口，Setapp 托管副本走现有管理来源 | Setapp 客户端管理 | 本次覆盖官网直装正式版 |
| 官网旧 ID，已查到 3.3.2 | 厂商变更 direct ID 前的历史副本，3.3.2 使用现今 App Store 的 ID | 厂商指引旧用户手动下载完成首次迁移。这里仅注册已分开的 direct ID | 厂商逐版历史仍公开 |

3.9.3 与 3.9.4 正式包未声明 `SUFeedURL`。对这类旧包，探针读取 Hog Bay appcast 同一未标频道条目的营销版本和 enclosure，标签为 Preview 的条目由原生 Sparkle 路径处理。官网把 3.9.3 及更早的更新日志归档在单独页面，DuoUpdater 按目标版本选择对应页面。旧 ID 与现今 App Store 版重合，历史迁移需另行验证直装来源识别。 [官网 appcast](https://www.hogbaysoftware.com/taskpaper/releases/index.xml) · [官网发布列表](https://www.hogbaysoftware.com/taskpaper/releases/) · [历史归档](https://www.hogbaysoftware.com/taskpaper/releases/history/) · [App Store 身份](https://itunes.apple.com/lookup?id=1090940630&country=us) · [Homebrew cask](https://formulae.brew.sh/cask/taskpaper)

## 夜扫覆盖

- `vendor:com.hogbaysoftware.TaskPaper3.direct:stable` 检查首个正式版本及其下载链接。
- `install:vendor:com.hogbaysoftware.TaskPaper3.direct:stable` 复用现有 vendor 安装验证，检查 DMG 下载和包内签名身份。该来源使用 Developer ID 验证。
- `changelog:com.hogbaysoftware.TaskPaper3.direct:-` 检查当前稳定版的发布说明，`changelog:com.hogbaysoftware.TaskPaper3.direct:-:<3.9.4` 检查官网历史归档。Preview 独立发行尚未纳入夜扫。

2026-11-28，本批用签名 Release CLI 对正式轨运行 `duo verify --vendor --changelog` 和 `duo verify-install --full`，该应用的版本源、日志和安装包均为 `ok`。

## 历史与实测

2026-12-08，旧发布页重定向至 Hog Bay 官网。新列表顶部为 3.10 Preview（488），首个稳定版为 3.9.4（487），下载地址为发布页下的 `487.dmg`。测得 488 的包内营销版本为 `3.10`，由其 `SUFeedURL` 中匹配构建号的条目标记 `preview`。历史归档保留 3.9.3 及更早版本。见 #2390、#2391。

2026-11-28 核对官网下载的 TaskPaper 3.9.3（484）及 3.9.4（487）。两个包都包含 arm64 和 x86_64，bundle ID 为 `com.hogbaysoftware.TaskPaper3.direct`，Team ID 为 `64A5CLJP5W`，严格代码签名及 Gatekeeper 公证验证均通过。当前 Preview 3.9.4 Preview（487）与正式包共用 direct ID、Team 和构建号，预览标志来自包内短版本。两条轨有各自的下载入口。 [正式版发布页](https://www.taskpaper.com/releases/) · [厂商 Preview 说明](https://support.hogbaysoftware.com/t/what-is-the-difference-between-taskpaper-preview-and-normal-taskpaper/1632)

实查 3.5（275）、3.5.1（276）和 3.6（285）旧官网下载仍使用相同 direct ID 和 Team，包为 pre-notarization 的 x86_64 Developer ID 签名。3.3.2（219）的官网包使用旧 ID `com.hogbaysoftware.TaskPaper3`。3.5 的发布说明把手工重新下载列为旧版变更 ID 后的迁移方式。 [厂商历史记录](https://www.taskpaper.com/releases/)

2026-11-28，在 Apple Silicon、macOS 27.3 上用签名 Release CLI 验证 3.9.3 → 3.9.4。官网下载 4,740,572 字节，停用副本实际原地替换成功。升级后复查为最新，bundle ID、原厂 Team、严格签名和公证均通过。生产日志路径读出 40 个版本，3.9.4 有 4 条原厂说明。已用官网 3.9.4 Preview 真包复查，识别为 Preview，正式轨未给出更新和日志。

2026-12-16，官网列表和 appcast 的 DMG 均迁至 downloads.hogbaysoftware.com，列表改用链接文本标注版本和构建号。稳定版仍为 3.9.4（487），跳过 3.10 Preview（488）。
