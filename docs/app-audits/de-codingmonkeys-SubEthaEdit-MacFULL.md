# SubEthaEdit

> 2026-12-12 · S · [官网](https://subethaedit.net/)正式版

## 分发与更新

[旧版 5.0.2](<https://subethaedit.net/Releases/SubEthaEdit-5.0.2.zip>) 与 [新版 5.2.4](<https://subethaedit.net/Releases/SubEthaEdit-5.2.4.zip>) 的 Bundle ID 均为 `de.codingmonkeys.SubEthaEdit.MacFULL`，Team 均为 `S76GCAG929`。新版为 Universal，要求 macOS 10.13 或更高版本。[正式版 appcast](https://subethaedit.net/appcast.xml) 中未见独立测试频道标签。[官网](https://subethaedit.net/)分别提供直装版和 [Mac App Store](https://apps.apple.com/app/id728530824) 入口，商店收据副本仍走商店。

## 历史与实测

官网 5.0.2 只有 x86_64，5.2.4 为 Universal。两个实包均无 SUFeedURL，默认来源链返回 unknown。为直装版补充厂商公开的 appcast。版本号与 5.2.4 最新实包一致，旧版 ZIP 的实际构建号为 9540，不能用 appcast 中的 9535 代替。日志页提供版本标题和分类列表。

Apple Silicon macOS 27.2 虚拟机中两个包都通过严格代码签名与 Gatekeeper 公证检查。

## 一键安装

`channel-verify` 与 `duo check` 检测到正式版更新。执行 `duo install de.codingmonkeys.SubEthaEdit.MacFULL --route sparkle --yes` 成功原位升级 5.0.2 (9540) → 5.2.4 (9813)。安装时依赖代码签名与 Team 校验。更新后严格代码签名检查通过，Team 未变，复检为最新。面板有 1 个版本，最新版有 2 条结构化说明。

## 夜扫覆盖

`sparkle:de.codingmonkeys.SubEthaEdit.MacFULL:stable` 登记正式版 feed。包内没有 SUPublicEDKey，夜扫仅核验安装包身份，不能证明 EdDSA 签名连续性。

`duo verify-install --full --only de.codingmonkeys.SubEthaEdit.MacFULL` 首次核验通过，核对了 Bundle ID 和签名 Team。

`duo verify --changelog --only de.codingmonkeys.SubEthaEdit.MacFULL` 通过，`changelog:de.codingmonkeys.SubEthaEdit.MacFULL:-` 解析到 1 个版本。

`duo verify --feed --only de.codingmonkeys.SubEthaEdit.MacFULL` 的 `feed:de.codingmonkeys.subethaedit.macfull` 通过版本解析与安装包可达性检查。
