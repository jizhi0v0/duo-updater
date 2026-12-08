# Foxmail for Mac（官网版）

## 基本信息

- Bundle ID `com.tencent.Foxmail`
- Team ID `5A4RE8SF68`（Tencent Mobile International Limited）
- 观测版本 `1.5.6`（`94576`）与 `1.5.8`（`95111`）
- 自更新机制为 Foxmail 自有 XML 请求。真包无 `SUFeedURL`、Sparkle、Electron 更新配置或 MyGo feed。

## 覆盖矩阵

| 发行来源 | 更新检测 | 一键安装 | 结构化日志 |
| --- | --- | --- | --- |
| 官网 Mac 正式版 | VendorProbe 读官网 DMG 跳转 | 同 Team、Bundle ID 与两项签名包版本校验的 DMG 路径，已通过 `1.5.6 (94576)` → `1.5.8 (95111)` 实机原地升级 | 官网 Mac 逐版本日志 |
| Mac App Store | 有收据的副本由 App Store 来源处理，VendorProbe 跳过 | App Store | 商店版日志未验证 |

## 覆盖清单

- 官网 DMG 的旧版 Intel 副本与新版 universal 副本有同一 Bundle ID 和 Team ID。两个真包的 `LSMinimumSystemVersion` 均为 `10.13`。旧版 Intel 副本可迁往含 arm64 和 x86_64 的新版。
- 官网中英文 Mac 页只发布一个正式下载入口。未找到公开 beta、canary、单架构下载或其他授权版。1.5.6 以前有官网日志，较早的真包与其 Bundle ID 未验证。
- 官网另有 App Store 下载按钮。中国区商店元数据返回相同 Bundle ID 和产品版本 `1.5.9`。App Store receipt 是来源隔离信号，未取商店包作签名与构建号比对。 [官网 Mac 页](https://www.foxmail.com/mac/) · [官网下载英文页](https://www.foxmail.com/mac/en/) · [Mac App Store](https://itunes.apple.com/cn/app/foxmail/id617950461?mt=12) · [Apple 查询接口](https://itunes.apple.com/lookup?id=617950461&country=cn)

## 更新检测

官网的 Mac 下载按钮返回 HTTP 302。GET 读取跳转地址即可判定版本，无需下载 DMG。只接受 Foxmail 官方 CDN 的 Mac 正式版文件名，`1.5.8.95111` 中前三段对应 `CFBundleShortVersionString`，末段对应 `CFBundleVersion`。官网四次发布沿用 `1.5.8`，所以用构建号比较并同时向用户显示产品版本。HEAD、Intel 和 Apple Silicon 请求均观测到相同的文件名。官网发布仍更新至 2026-06-18，未发现官方停服公告。 [官网下载](https://www.foxmail.com/mac/download) · [Mac 日志](https://www.foxmail.com/mac/)

自更新 XML 接口用于取证。对 `1.5.6 (90000)` 和 `1.2 (10000)` 的请求返回 `1.5.6.94576`。请求 `1.5.8 (95000)` 与 `1.5.8 (95111)` 均返回 `Status=0`。因此接入手动可下载的公开正式版，保留该接口服务端分配规则为未知。 [Foxmail 自更新接口](https://datacollect.foxmail.com.cn/macfoxmail/cgi-bin/macfoxmailupdate)

## Changelog

从官网 Mac `article` 读取版本、日期和有序条目。中英文页面共用结构。官网用多个日期重复同一产品版本，Duo 的解析器对同版本保留最新一项。官网未公布这些重复历史条目的构建号。Windows 日志和商店版日志不参与。 [官网日志](https://www.foxmail.com/mac/)

## 一键安装

- 读的是用户可手动下载的公开 GA。实际下载重新访问官网按钮取得短效签名地址。若期间换包，两项签名版本一致性检查会拒绝与所报版本不符的载荷。
- 两份均为直接提供 `Foxmail.app` 的 DMG。两个 App 均通过严格深度签名检查，`spctl` 均返回 `source=Notarized Developer ID`。官网未公布摘要。沿用安装器签名与身份闸门。
- 两版均有 `LaunchFoxmailHelper.app` 登录项，声明 `LSBackgroundOnly`。其 Mach-O 引用启动 Foxmail、检查运行应用和退出相关方法。未观察运行中替换或自更新并发行为。
- 已在 Apple Silicon 虚拟机（macOS 27.2 / 26B123）以签名 Release `duo-cli` 完成关闭状态原地升级实测：`1.5.6 (94576)`（`x86_64`）经 `duo install com.tencent.Foxmail --yes --json` 下载 34,950,527 字节升至 `1.5.8 (95111)`（`x86_64 arm64`），inode 替换（`12229283` → `12233779`），`codesign --verify --deep --strict` 与 `spctl`（`Notarized Developer ID` / `5A4RE8SF68`）均通过，升级后 `duo check` 报 `up-to-date` 并生成恢复点备份。

## 增量更新与已停放整包

| 能力 | 客户端证据 | 服务端或运行结果 | Duo |
| --- | --- | --- | --- |
| 增量更新 | 自更新程序包含 `PackageURL` 和 `PackagePage` | 旧版 XML 应答提供完整 DMG | 使用完整 DMG |
| 发布分配 | 请求发送产品名、版本、构建号、请求类型 | 模拟旧版与 1.5.8 的应答不同，分配规则未知 | 使用公开 GA |
| 已停放整包与自更新并发 | 未验证下载停放协议 | 未运行 Foxmail，未观测停放或竞争 | 未接入停放复用 |

## 夜扫覆盖

现有注册表自动枚举 `vendor:com.tencent.Foxmail:stable` 与 `changelog:com.tencent.Foxmail:-`。DMG 安装计划加入包字节与身份扫描 `install:vendor:com.tencent.Foxmail:stable`。三项覆盖官网稳定版，无须新增通用 feed 项。Mac App Store 仍由商店负责。

在 Apple Silicon 虚拟机以签名 Release `duo-cli` 执行 `duo verify --only com.tencent.Foxmail --no-installed --allow-stale-binary` 与 `duo verify-install --full --only com.tencent.Foxmail --allow-stale-binary`，两者均退出 0：`verify` 三项全绿（`vendor probe`、`changelog`、`changelog gap`），`verify-install --full` 下载 34,950,527 字节，通过解包、签名和版本一致性校验，识别为 `com.tencent.Foxmail / 5A4RE8SF68`（`1.5.8 / 95111`，`arm64` / `x86_64`，`LSMinimumSystemVersion 10.13`），零告警。这是首次检查，未写入夜扫基线。

## 如何复验

用 `application-test` 的 `feed-discover` 和 `channel-verify <Foxmail.app> --expect stable` 检查官方 DMG 中解出的 App。用 `codesign --verify --deep --strict` 和 `codesign --verify --check-notarization` 检查两份 App，再对照签名 plist 与 URL 中的版本。测试包仅在临时目录内检查。

`feed-discover` 未发现通用 feed。真包 `channel-verify` 两次均退出 0，旧版显示 `UPDATE 1.5.6 (94576) → 1.5.8 (95111)`，新版显示 `up to date`，两份均由 Vendor 来源应答。日志栏实测输出如下。

```text
changelog pane  recipe changelog:com.tencent.Foxmail:-: 12 entries; newest 1.5.8: 2 items, headings []; first items ["New: Support for Apple Silicon;", "Optimization: Fix some bugs;"]
```

将两个签名 App 交给同一安装版本闸门，`1.5.8 (95111)` 通过，`1.5.6 (94576)` 返回 `packageVersionMismatch`。

## 历史与实测

2026-12-08 通过官网按钮与自更新 XML 响应下载两个真实 DMG。`dl.foxmail.com` 直链不带短效签名参数返回 HTTP 403，复验时需从获取入口重新取签名链接（旧版向自更新 XML 接口以 `<Product>Foxmail for Mac</Product>`、`<Version>1.5.6</Version>`、`<Build>90000</Build>`、`<Type>1</Type>` 请求即可取到带签名参数的新链接）。

| CDN 资产文件名 | 获取入口 | 产品版本 | 构建号 | 架构 | SHA-256（实测） |
| --- | --- | --- | --- | --- | --- |
| `Foxmail_for_Mac_1.5.6.94576.dmg` | [Foxmail 自更新接口](https://datacollect.foxmail.com.cn/macfoxmail/cgi-bin/macfoxmailupdate) | `1.5.6` | `94576` | x86_64 | `c7a4e6b0892f06b432e1f079ebe80f33740eb9e2ca3cf1a4a83149e8015f0bbd` |
| `Foxmail_for_Mac_1.5.8.95111.dmg` | [官网下载](https://www.foxmail.com/mac/download) | `1.5.8` | `95111` | x86_64、arm64 | `09ea332fe49a29c8ad782efc2e52d6cc15827c4fd1ee6b080857eca00a63f10f` |
