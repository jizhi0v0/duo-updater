# AdGuard for Mac

## 基本信息

- Bundle ID `com.adguard.mac.adguard`，Developer ID Application 与 Installer Team ID 均为 `TC3Q7MAJXF`。
- 观测版本为正式版 2.20.4（2641）、2.20.5（2645），Beta 2.20 RC 1（2624）、2.20.5 RC 1（2646），Nightly 2.21 Nightly 4（2640）、2.21 Nightly 5（2644）。
- 官网完整客户端使用 Sparkle。其 [GitHub 仓库](https://github.com/AdguardTeam/AdguardForMac) 是公开问题追踪和历史包入口，客户端源码未公开。AdGuard Mini 是 [独立的 Mac App Store 产品](https://kb.adguard.com/kb/adguard-mini-for-mac/installation/)。

## 覆盖矩阵

| 轨道 | 厂商直接下载与 Sparkle | Homebrew cask | Mac App Store | GitHub |
| --- | --- | --- | --- | --- |
| 正式版 | 签名 appcast 检测，macOS Installer | `adguard` 同版签名 PKG，`auto_updates: true` | — | 正式版历史包 |
| Beta | 签名 appcast 检测，macOS Installer | — | — | Beta 历史包 |
| Nightly | 签名 appcast 检测，macOS Installer | `adguard@nightly` 同轨签名 PKG，`auto_updates: true` | — | — |

## 覆盖清单

- 2.7.0.1094、2.11.0.1292（正式版）、2.11.0.1290（Beta）、2.17.3.2020 和当前三个轨道的真实 PKG 载荷采用同一 Bundle ID、Team ID 和 Ed25519 公钥。以上旧包包含 arm64；2.7 正式版使用 `static.adguard.com/mac/adguard-release-appcast.xml`，2.11 正式版与 Beta 使用 `static.adtidy.org/mac/adguard-<轨道>-appcast.xml`，2.17.3 与当前版使用带轨道子目录的 URL。三个现行 feed 和所实测的旧 feed 均返回对应轨道。
- 完整版的许可状态不参与 DuoUpdater 的公开 feed 和包选取。App Store 和 TestFlight 不属于完整客户端的发包入口。

## Channel 详情

| 轨道 | 真实包的 `AGChannel` | 当前 `SUFeedURL` 路径 |
| --- | --- | --- |
| 正式版 | `release` | `/mac/release/adguard-release-appcast.xml` |
| Beta | `beta` | `/mac/beta/adguard-beta-appcast.xml` |
| Nightly | `nightly` | `/mac/nightly/adguard-nightly-appcast.xml` |

轨道标签来自已签名包中的 `AGChannel`。Sparkle 从该包声明的 URL 独立取版本，Beta 的 `2.20 RC 1` 和 Nightly 的 `2.21 Nightly 4` 也无需从营销版本推断轨道。当前审计验证了三个发包变体；应用内切轨偏好与运行时请求仍待实测。

## 更新检测

`feed-discover` 对正式版、Beta、Nightly 和旧版均返回 `declared`。通用 Sparkle 路径比较 appcast 的 `sparkle:version` 与 `CFBundleVersion`，展示 `shortVersionString`。2026-12-10 的三个 appcast 各返回一条无 channel tag 的版本，分别为 2645、2646、2644，并将本轨道下载标记为 `installationType="package"`。未接入额外 VendorProbe 或 GitHub 版本规则。

## 按架构 / 按 OS 分轨

核对的包是含 `x86_64` 和 `arm64` 的 Universal 应用，无需按 CPU 另取 feed。现行正式版和 Beta 最低为 macOS 12.7.6，Nightly 最低为 macOS 13，appcast 声明相应 `minimumSystemVersion`。

## 增量更新（delta / binary patch）

| 客户端能力 | 服务端实际下发 | DuoUpdater 路线 |
| --- | --- | --- |
| 厂商发布历史说明其客户端支持增量更新，真实包内含 Sparkle | 2026-12-10 读取三个现行 appcast，均只列整包 DMG、EdDSA 和长度，无 delta enclosure | 现行更新使用完整 PKG |

## 已停放整包（自更新器下完、还没装的那份）

| 客户端能力 | 本次实际停放了什么 | DuoUpdater 路线 |
| --- | --- | --- |
| 存在 Sparkle 框架 | 旧版首轮运行后，按时间标记查询用户缓存、Application Support 和 Containers，没有找到 AdGuard/Sparkle 新增且大于 8 MiB 的文件。自行检查并下载完成的独立阶段待实测 | 此更新使用 PKG 下载和 Installer 交接，尚无可宣称复用的整包布局 |

## Changelog

appcast 的 `releaseNotesLink` 经过厂商跳转，按轨道和语言返回更新说明。结构化提取保留段落、清单、分节与图片。Nightly 页面使用四段包版本，Beta 页面可能晚于 appcast 发布，不能把页面最新一条等同于当前下载的 release notes。候选版本的 `changelog pane` 原文待记录。

## 一键安装

- DuoUpdater 下载并校验 Sparkle 签名，挂载约 100 MB 的 DMG，验证并把其中的 `AdGuard.pkg` 交给 macOS Installer。安装器与应用载荷均由同一开发者签名。公开 appcast 读取轨道最新并包含 `phasedRolloutInterval`，三个包均可通过公开 URL 下载。
- 三个现行轨道的 PKG 包含系统级组件。`preinstall` 读取旧的 AdGuard 默认值，迁移相应偏好，并停止 `com.adguard.mac.adguard.helper`。`postinstall` 结束应用自身的 Native Messaging 进程，执行 `install_adguard` 安装 Helper，复制旧共享数据再删除旧共享路径。PackageKit 用签名的 `Distribution` 中的 `<must-close>` 处理主应用退出。
- 交接由 macOS Installer 控制。在 VM 的原生 Installer 对照中，2.20.4 运行时会弹出 Close Application and Install / Cancel。取消时旧应用 PID 28188、Helper PID 28148 与 2641 安装回执均保持不变。首次设置的证书弹窗占用时，应用收到 Quit AppleEvent 后因 responder chain 校验拒绝退出，Installer 停在 must-close，未安装。新构建的 Workbench 关闭与运行场景待验证。
- `PackageInstallTrust` 不授权 AdGuard 进入 DuoUpdater root helper。该路线依赖图形 Installer 执行厂商 `must-close` 和权限提示，更新不会加入无人值守 helper 安装。

## 夜扫覆盖

`AuditedUpdateFeeds` 枚举 `sparkle:com.adguard.mac.adguard:` 下的 `stable`、`beta`、`nightly`、`stable:legacy-feed`、`beta:legacy-feed` 和 `stable:legacy-adguard-cdn`。旧版 Nightly 的两个扁平 URL 均返回与现行 Nightly 同一 enclosure；未找到声明这些 URL 的可核对历史 Nightly 包。候选版本的 `duo verify` 和 `duo verify-install --full` 结果待记录。

## 如何复验

1. 从 [官方历史发行](https://github.com/AdguardTeam/AdguardForMac/releases) 获取签名的历史 DMG。以只读方式挂载，`pkgutil --check-signature` 和 `spctl -a -vv -t install` 验证其中的 PKG，再 `pkgutil --expand-full` 检视应用、`Distribution` 和脚本。
2. `.agents/skills/coverage-discovery/scripts/check-bundle.sh --diff <2641.pkg> <2645.pkg>` 验证两包版本、Team、架构和 appcast 一致性。`swift run --package-path application-test channel-verify <解出的 Adguard.app> --expect <轨道>` 核对真实包映射。
3. 在 Apple Silicon VM 中通过 Workbench 触发更新。先试退出状态，再以旧版运行状态观察 Installer 的关闭请求、拒绝处理及后续安装。由 PackageKit 时间、主进程 PID、Helper PID 和安装回执互证。

## 历史与实测

2026-12-10 独立审计使用厂商现行和历史 PKG，VM 为 macOS 27.2（26B123）。正式版 2641 和 2645 的 DMG 根目录均为 PKG；不使用 DMG 应用交换。正式版较早的 2.11.0 包仍有 arm64 和相同 Ed25519 公钥，检查未执行该历史安装包的脚本。
