# Sill

## 基本信息

- Bundle ID 为 `me.saffer.sill.mac`，Developer ID Team 为 `9B2KKVM937`。
- 观测版本（2026-12-04）为 stable `0.6.2 (1612)`、nightly `0.6.3 (1938)`。
- macOS 版从官网、GitHub Releases 和厂商 Homebrew tap 分发。iPhone 和 iPad 的 App Store、TestFlight 是配套客户端。macOS 版从 0.6.2 起可自更新，读取 GitHub Releases 与厂商签名的 manifest。 [官网](https://getsill.app/download) · [发布记录](https://github.com/Saffsanity/sill/releases) · [厂商 cask](https://github.com/Saffsanity/homebrew-sill/blob/main/Casks/sill.rb)

## 覆盖矩阵

✓ 已有接入。△ 部分覆盖。— 无此分发源。

| 渠道 | Sparkle | Homebrew | MAS | GitHub | VendorProbe |
|---|---|---|---|---|---|
| Stable | — | ✓ 厂商 tap 的收据由通用源识别 | — | ✓ 识别已知稳定版，逐版本标签 | — |
| Nightly | — | — | — | 固定 tag 提供 ZIP 和发布说明 | ✓ 有包内标记的构建，一键 |

官网和 GitHub 安装的稳定版由 GitHub Releases 源检查。厂商 tap 的 Caskroom 收据仍管理稳定版；若 Sill 自己在原位置换成带标记的 nightly，稳定版 tap 让位给 nightly probe。

## 覆盖清单

| 副本 | 观测版本 | 渠道证据 |
|---|---|---|
| 早期与当前 stable | 0.3.0 (214)、0.3.1 (301)、0.4.0 (498)、0.5.1 (563)、0.6.0 (1276)、0.6.1 (1388)、0.6.2 (1612) | 七个发布版 ZIP 的 plist 均无 `SillChannel` |
| 带标记的 nightly | 2026-11-25 的 0.6.3 (1754)、2026-11-30 的 0.6.3 (1938) | 两个签名包的 plist 均有 `SillChannel=nightly` |
| 早期 nightly | 2026-10-29 首个发布起，至少在 2026-11-12 引入标记之前 | 历史脚本保留同 bundle ID 和签名身份，尚未写入 `SillChannel`。首批包已滚出公开资产列表，未实查旧包或确认完整 build 清单。 [早期发布脚本](https://github.com/Saffsanity/sill/blob/5782682/Scripts/release.sh) · [加入标记的提交](https://github.com/Saffsanity/sill/commit/2f09674) |

上述九个实测包的 bundle ID、Team ID 相同，`codesign --verify --deep --strict` 均通过。包名都是 `Sill.app`，均无 `SUFeedURL`。

## Channel 详情

Stable 和 nightly 共用 bundle ID。较新的 nightly 由包内 `SillChannel` 识别。引入标记之后，厂商才将营销版本升到 0.6.2，因此 0.6.2 起未标记的包按 stable 处理。较早未标记的包要匹配已核实的官方 stable `(version, build)`，其余标成未确定并停止检查。 [标记提交](https://github.com/Saffsanity/sill/commit/2f09674) · [升到 0.6.2 的提交](https://github.com/Saffsanity/sill/commit/6e95caa)

`Use nightly builds` 在 0.6.2 起可用，存在厂商 Data Protection Keychain 的专属 access group。这次接入跟随包的轨道。用这个开关加入 nightly、把 nightly 换回正式版，仍由 Sill 自己负责。Sill 原生自动更新只装正式版，nightly 要用户点 **Update Now**。 [设置存储](https://github.com/Saffsanity/sill/blob/v0.6.2/Sources/SillMenuBar/AutoUpdateStore.swift#L65-L99) · [厂商选择规则](https://github.com/Saffsanity/sill/blob/16a7d44/Sources/SillMenuBar/UpdateInstallPolicy.swift#L259-L278)

## 更新检测

- Stable 复用 `GitHubReleaseRule`，读取 `v<version>` 标签和 `Sill.zip` 资产。
- Nightly 共用 `nightly` prerelease，日期加 commit 命名的包留存最近七组。`VendorProbe` 用厂商的 nightly Ed25519 公钥验证 `Sill-nightly.zip.manifest`，再交出版本、build、签发时间和同一份 manifest 的 ZIP 摘要。沿用厂商顺序，先比较营销版本，同版本用 build 决定。 [发布脚本](https://github.com/Saffsanity/sill/blob/16a7d44/Scripts/release.sh#L766-L826) · [签名 manifest](https://github.com/Saffsanity/sill/releases/download/nightly/Sill-nightly.zip.manifest)

## 按架构 / 按 OS 分轨

已查九个包的最低系统均为 macOS 14.0。0.3.0 至 0.5.1 的公开 ZIP 为 arm64，0.6.0 至 0.6.2 及两份实测 nightly 为 universal。Apple Silicon 上可原生运行各组。

## 增量更新与已停放整包

厂商自更新路径下载完整 ZIP，manifest 给出总大小和 SHA-256。所查 stable/nightly 的 release 无 delta 资产。厂商安装过程中有临时 staging，未实测有待装整包时的布局，DuoUpdater 无 Sill stash 适配。 [下载实现](https://github.com/Saffsanity/sill/blob/16a7d44/Sources/SillMenuBar/UpdateInstaller.swift#L223-L258)

## Changelog

- Stable 的 GitHub 发行说明按正式版标签结构化解析，Homebrew 副本也用这一份历史。
- Nightly 日志保留自上一正式版以来的 PR 小节，标题和日期取正文的 `Newest` 行。历史构建的附件列表只包含日期、commit 和下载链接。 [Nightly 正文](https://github.com/Saffsanity/sill/releases/tag/nightly)

## 一键安装

- Stable 装人人可手动下载的正式版 ZIP，使用 GitHub 发布摘要及现有 bundle ID、Team 和公证检查。厂商自更新的暂停指令属于 Sill 自己的更新器。
- Nightly 装该轨的最新 ZIP。下载用固定 URL，字节必须与选中 manifest 的摘要一致，包内版本和 build 也要与签名内容一致。两次请求之间换包时安装校验会拒绝，重新检查后可拿到新组合。 [Nightly 资产元数据](https://api.github.com/repos/Saffsanity/sill/releases/tags/nightly)

## 夜扫覆盖

Stable GitHub rule（`github:Saffsanity/sill:stable`）、nightly VendorProbe（`vendor:me.saffer.sill.mac:nightly`）和两轨 Changelog 由各自 registry 枚举。无标记且无法确认轨道的早期副本没有自动更新入口。

## 如何复验

1. 在 Apple Silicon macOS 上从 [stable releases](https://github.com/Saffsanity/sill/releases) 和 [nightly release](https://github.com/Saffsanity/sill/releases/tag/nightly) 下载 ZIP 并用 `ditto -x -k` 解开。
2. 对 `Sill.app/Contents/Info.plist` 读取 `CFBundleIdentifier`、`CFBundleShortVersionString`、`CFBundleVersion`、`SillChannel`、`LSMinimumSystemVersion`。用 `codesign -dv` 查看 Team，`codesign --verify --deep --strict` 验封印，`spctl --assess --type execute -vv` 确认最新包公证。
3. 用 `duo diff` 对比 2026-11-25 的日期版 ZIP 解出的 bundle 和最新 ZIP 解出的 bundle。实测输出为 `0.6.3 (1754)` → `0.6.3 (1938)`，共同 bundle 的签名身份、entitlements、最低 macOS 和更新 feed 均未变。
4. 从各轨读取与 ZIP 同名的 `.manifest`，用 `shasum -a 256` 对比 `sha256` 行。本次两轨匹配。

## 历史与实测

- 2026-12-04，VM 核对七个 stable 和两个 nightly 的原始 ZIP。两轨最新包通过 Gatekeeper，实际 ZIP 的 SHA-256 与各自 manifest 一致。Stable 和 nightly 都带同一个 Sill 专属 Keychain access group。
- 2026-12-04，`duo verify-install --only me.saffer.sill.mac --full` 下载并检查了两个安装包，均通过。Stable 为 `0.6.2`，nightly 为 `0.6.3`，均返回 `me.saffer.sill.mac / 9B2KKVM937`。
