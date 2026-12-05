# Nagram for macOS

## 覆盖清单

| 副本 | 观测版本及标识 | 更新路径 |
| --- | --- | --- |
| Swift 直装测试版 | `xyz.nextalone.nagram`，13.1.0 test.3 至 13.2.0 test.2 | 读取 [Nagram-macOS Releases](https://github.com/NextAlone/Nagram-macOS/releases)，打开对应发布页手动安装 |
| Swift 早期直装测试版 | `xyz.nextalone.nagram.macos`，13.1.0 test.1 / test.2 | 同一发布仓库，匹配 `Nagram-Native` 归档。test.3 换了 bundle ID，厂商说明为另一个可并存的应用 |
| Swift Mac App Store / TestFlight | `xyz.nextalone.nagram`，[App Store](https://apps.apple.com/app/id6781000861) | 由现有商店或 TestFlight 流程处理 |
| Qt 版 Nagram Desktop | `xyz.nextalone.nagram.desktop`，7.4.6.1 | 属于 [Nagram-Qt](https://github.com/NextAlone/Nagram-Qt/releases)；本次未接入独立检测，厂商包自带更新器 |

## 更新检测和发布说明

- Swift 测试包的 `SUFeedURL` 仍指向 Telegram 的 `https://mac-updates.telegram.org/updates/versions.xml`。Sparkle 来源跳过这两个 Nagram 标识上的 Telegram 更新域名。Telegram 客户端及 Nagram 将来声明的独立域名仍走通用流程。
- GitHub 只接受带对应 ZIP 或 DMG 的公开测试发布。标签 `v13.2.0-283469-test.2` 给出营销版本和构建号。选择时比较两者，同为 13.2.0 时仍会检出 283468 → 283469。当前 ID 与旧 ID 各自只匹配对应归档。发布说明由通用 GitHub Markdown 解析器结构化。
- [13.4.0 的发布文档](https://github.com/NextAlone/Nagram-macOS/blob/main/docs/nagram/releases/13.4.0.en.md) 描述了商店和直装发布方式。2026-12-05 查到的公开 GitHub Releases 只有测试包，因此规则以实际发布的测试包标签和资产为依据。

## 安装

- Swift 公测包为 universal，最低 macOS 12。实测包通过深度、严格的代码签名校验，使用 Nagram 的 Apple Development Team `7P8CLHDH5G`，Gatekeeper 拒绝这些未公证的发行包。DuoUpdater 提供发布页，由用户按厂商说明安装。
- 两个 Swift bundle ID 使用各自的包，不做原位迁移。厂商 [13.1.0 test.3 说明](https://github.com/NextAlone/Nagram-macOS/releases/tag/v13.1.0-283359-test.3) 将改名后的应用作为可并存的安装处理。
- 测试包未公布 Nagram 专用自动更新源或增量包。已观测的 Apple Development 签名不适用 ad-hoc 摘要安装；13.4.0 文档中的 ad-hoc 直装包尚无可验证的公开归档。

## 夜扫覆盖

- 版本和资产匹配由 `duo verify --github --only xyz.nextalone.nagram` 枚举，覆盖 `github:NextAlone/Nagram-macOS:stable` 与 `github:NextAlone/Nagram-macOS:stable:legacy`。2026-12-05 实跑两条均通过。
- 两条规则均提供手动更新，因而没有 `verify-install` 安装字节检查。Telegram 的 appcast 与 Nagram 的包无关，未加入 Nagram 的夜扫清单。

## 历史与实测

- 2026-12-05，macOS 27.2 (26B123) Apple Silicon VM：官方 Swift 13.2.0 build 283468 / 283469 与 Swift 13.1.0 build 283358 都携带 Telegram feed，Team 为 `7P8CLHDH5G`。同一 feed 中的 Telegram 13.3.0 build 283603 和 13.4.0 build 283679 均为 `ru.keepcoder.Telegram`，Team `6N38VWS5BX`。旧版 `duo install` 下载当日 feed 顶部的 Telegram 13.4.0，复现 Team Identifier mismatch，保留 Nagram build 283469。
