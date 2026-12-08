# Little Snitch

## 基本信息
- Bundle ID: `at.obdev.littlesnitch`
- Team ID: `MLZF7K7B5R`
- 已验证版本: Stable short/build `6.4.1` / `7212`；Nightly short/build `6.5 nightly (7301)` / `7301`
  （两者均从 obdev 官方 dmg 挂载后直接读 `Info.plist` 得到，2026-08-29；未对安装副本取证，未装机验证）
- 自更新机制: 厂商自研（`Little Snitch Software Update.app`，非 Sparkle）

## 覆盖矩阵

> ✓ = 已接入  ○ = 可接入(未实现)  ✗ = 已调查不可行  — = 不适用

|              | Sparkle | Homebrew | MAS | GitHub | VendorProbe |
|--------------|---------|----------|-----|--------|-------------|
| **stable**   | —       | ✗        | —   | —      | ✓           |
| **nightly**  | —       | ✗        | —   | —      | ✓           |

当前生效源（`UpdateChecker` 优先链中第一个应答的）: **VendorProbe**。

- Homebrew cask `little-snitch` 是 `auto_updates: true`（`brew info --cask little-snitch`），按
  `HomebrewCaskSource` 的既有逻辑（`guard !entry.autoUpdates else { return nil }`）被跳过；
  `little-snitch@nightly` 同样 `auto_updates: true`。这正是本次审计的起点：两个 cask 都存在，
  但两个都不能作为检测源。
- 两个真实挂载的 `.app`（stable dmg、nightly dmg）都没有 `SUFeedURL` — 不是 Sparkle。

## Channel 详情

| Channel | Bundle ID | 独立/共享 | 检测信号 | 门控方式 | 状态 |
|---------|-----------|----------|---------|---------|------|
| stable  | `at.obdev.littlesnitch` | 共享 | （无信号即为 stable，见下） | VendorProbe `channel: .stable` | ✓ |
| nightly | `at.obdev.littlesnitch` | 共享 | `CFBundleShortVersionString` 内嵌单词 "nightly"（`"6.5 nightly (7301)"`） | `ReleaseChannel.detect()` 新增 0.7 步 + VendorProbe `channel: .nightly` | ✓ |

Pattern：**同 bundle id、无应用内偏好开关**——stable 与 nightly 是两个完全独立的下载
（Homebrew 用 `conflicts_with` 互斥），只是碰巧共享一个 bundle id。这本该是 Pattern D
（不可判定）的形状,但 obdev 把 channel 词直接烤进了 `CFBundleShortVersionString`
本身,所以实际可判定——只是判定逻辑不在既有的任何一步里（既不是 dash-tail 形状,也不是
Mozilla 的 `aN`/`bN`/`esr` 形状,是空格 + 括号构建号）,`ReleaseChannel.detect()` 因此新增了
专门的 bundle-id 限定规则（0.7）。

**FEED-VS-BUNDLE 陷阱**（已在真实机器上验证过、不是猜的）：obdev 自己的版本 feed 把 nightly
条目的 `BundleShortVersionString` 精简成裸的 `"6.5"`，抹掉了真实安装包里的
`" nightly (7301)"` 后缀。channel 判定绝不能信这个字段——`ReleaseChannel.detect()`
读的是**真实安装的** `CFBundleShortVersionString`（来自 `AppScanner` 直接读 plist），
不是 feed 的镜像；而两个 VendorProbe recipe 用 `versionIsBuild: true` 比较 `BundleVersion`
（`7301`/`7212`，与真实 `CFBundleVersion` 逐字节相同），完全绕开了这个被裁剪的字段。

## 更新检测

- **未采用**厂商真实客户端使用的动态端点
  `sw-update.obdev.at/update-feeds/software-update.php`（`Little Snitch Software Update.app`
  二进制里的字符串确认了这个 URL）：明文 GET 直接回 `Malformed Request`，真实请求体的字段
  未知——需要抓包真实客户端的请求才能确认参数（本次未做，见「已知问题」）。
- **采用**了 obdev 另外公开的**静态**版本 feed:
  `https://sw-update.obdev.at/update-feeds/littlesnitch6.plist`。这不是猜的端点——它是
  Homebrew 官方 `little-snitch` cask 的 `livecheck` 块自己用来核对新版本号的同一个 URL
  （`Casks/l/little-snitch.rb`），即第三方（Homebrew）已经在长期依赖这个端点做同一件事。
  是一个 XML plist 数组，每个 release lifecycle（`nightly`/`final`）一条记录,含
  `BundleVersion`/`BundleShortVersionString`/`DownloadURL`/`DownloadPageURL`/
  `ReleaseNotesURL`/`InstallationMechanism`。
- Recipe 用 `entryStartPattern` 把两条记录切开,`final`/`nightly` 关键字锚定各自记录的
  `BundleVersion`,不依赖 feed 里两条记录谁先谁后。
- **两个 nightly 周期之间** feed 只剩 `final` 一条记录（`download-nightly.html` 同时 302 到
  stable 下载页）。nightly recipe 用 `trackClosedPattern`（"所有 lifecycle 都是 `final`"）
  把它读成轨道关闭 → `.notApplicable`,不红、`duo verify` 记为 skipped;stable recipe 把
  单条记录当作一个条目切片,不再报 `entryPatternNoMatch`（#861、#862）。
- **版本方案**：feed 的 `BundleVersion` 与真实安装包的 `CFBundleVersion` 逐字节一致
  （stable `7212`、nightly `7301`），`versionIsBuild: true`。
- **是"轨道最新"还是"本机被分配"**：这个端点不带任何设备标识或分批参数,是一份公开的静态
  文件,人人拿到同一份内容,且每个 lifecycle 都有一个公开、免登录的官网下载页
  （`obdev.at/littlesnitch/download.html` / `download-nightly.html`）——即这个端点读到的
  版本,任何人都能在官网手动下载到同一个构建,不存在"厂商还没把这个构建分配给这台机器"的风险,
  与 Claude `/latest` 那类端点是同一类安全论证。

## 增量更新（delta / binary patch）

| | 客户端能力 | 服务端实际下发 | 我们能否消费 |
|---|---|---|---|
| 结论 | 无 | 无 | 不适用 |
| 证据 | feed 每条记录的 `InstallationMechanism` 都是字面量 `"ReplaceBundle"`（整包替换,不是增量补丁）;`Little Snitch Software Update.app` 二进制的字符串里没有 `delta`/`bspatch`/`hdiff`/`diffpatch` 等任何增量相关词（`strings -a` 扫描,2026-08-29） | 同一份 feed 记录里除 `DownloadURL` 外没有任何 delta/patch 字段 | — |

- 格式: 厂商自有更新机制,整包替换,无增量。
- 阻塞项: 无（本身就不需要增量）。

## Changelog

- Stable 有公开的整页发布历史 `https://obdev.at/products/littlesnitch/releasenotes6.html`
  （200,77KB,人类可读的分版本页面）,已设为 stable recipe 的 `changelogURL`。
- Nightly **没有**对应的整页历史,只有 feed 里指向 `releasenotes-legacy-swu.php?version=<build>`
  的单版本片段接口——把它写死进 recipe 会随着下一个 nightly 发布而失效（版本号写死了）,所以
  nightly recipe 的 `changelogURL` 留空,渲染为"无发布说明"而不是一个会静默过期的链接。
- ChangelogRecipe（stable）: 已接。正则读 `releasenotes6.html` 的每个 `<div class="changelog-entry">`:
  版本取 h3 里的 marketing 版本（`6.5`,与 stable probe 的 `displayVersionPattern` 同一口径,不取
  span 里的 build）,日期取 `<div class="date">`,条目是 `<li>` 与 `<p>` 按文档顺序（hot fix 版只有
  `<p>`）,`<h4>`/`<h5>` 渲染为小标题。页面只列正式版,没有 nightly/beta/preview 条目;recipe 设
  `channel: .stable` + `excludedChannels: [.nightly]`,nightly 副本不拿这页（否则查找阶梯的回退会把
  stable recipe 给它）。
- Recipe 状态: 已有（stable 的 probe `changelogURL` + ChangelogRecipe）/ 故意不加（nightly）。

## 一键安装

- 状态: **仅检测,未接一键**。
- 阻塞: Little Snitch 是内核扩展类安全软件的现代等价物——真实挂载的 stable dmg 显示它现在用的
  是 **System Extension**（`Contents/Library/SystemExtensions/at.obdev.littlesnitch.networkextension.systemextension`,
  内含 XPC 服务 `at.obdev.littlesnitch.networking.xpc`）而非传统 kext（cask 的 `zap` 块里那条
  `/Library/Extensions/LittleSnitch.kext` 路径是历史遗留清理项,不是当前机制）,外加一个
  根目录下的守护体系（`/Library/Little Snitch/`）。feed 把 `InstallationMechanism` 标成
  `ReplaceBundle`——这与本仓库 `VendorInstaller` 做的事（校验 Team ID 后整包替换 `.app`）
  形状一致,理论上应该可行,厂商自己的更新器显然就是这么做的。但这条路径**没有在真实机器上
  跑通验证**：单纯换 `.app` 是否会让系统在下次启动时正确重新激活/续期已批准的 System
  Extension,还是会触发用户需要重新走一遍系统授权（甚至短暂断网防护）,未经实测确认，而
  Little Snitch 是一个防火墙,这类失效的代价（悄悄失去防护或短暂全断网）比大多数 app 高得多。
  按 CLAUDE.md「只做被要求的事」,本次只接测速,一键留给后续单独验证任务。
- 若要继续: 需要在一台真实安装了 Little Snitch 的机器上,用旧版 dmg 装出一个可升级的旧构建,
  跑一次真正的 `VendorInstaller` 换包,观察系统扩展批准状态是否保留、网络过滤是否无缝衔接。

## 已知问题

- 真实客户端使用的动态端点 `software-update.php` 的请求参数未知（明文 GET 回
  `Malformed Request`）。目前不需要它——静态 `littlesnitch6.plist` 已经覆盖了两个 channel——
  但如果 obdev 未来收紧或撤下这个 Homebrew 也在用的静态 feed,需要抓包真实客户端才能迁移。
  这一点现场无法确认,记录在此。

## 建议下一步

1. 一键安装可行性: 需要一台真实安装了 Little Snitch 的机器做红→绿验证（装旧版 → 用
   `VendorInstaller` 换包 → 确认 System Extension 批准状态与网络过滤不受影响）,再决定是否给
   两个 recipe 加 `install:`。
2. 如果之后需要迁移掉 `littlesnitch6.plist`（主版本号硬编码,或 obdev 撤下该端点）,需要抓包
   真实 `Little Snitch Software Update.app` 对 `software-update.php` 发出的请求,确认参数形状。

## 历史与实测

从 recipe 注释迁出（2026-09-14）。正文逐字，只去掉了行首 `// `；每组标明出处。

### Recipes/at-obdev-littlesnitch.swift — stable VendorProbe（`littlesnitch6.plist` 的 `final` 条目）

2026-12-08，同一个 `littlesnitch6.plist` 提供 6.6（7314，最低 macOS 14.0）和 7.0（8100，最低 macOS 15.4）。稳定版探针先按条目的 macOS 上下限筛选，再比较构建号。稳定版日志的主配方 `changelog:at.obdev.littlesnitch:stable` 读取[当前发布说明](https://obdev.at/products/littlesnitch/releasenotes.html)，`changelog:at.obdev.littlesnitch:stable:<7` 读取[6.x 归档](https://obdev.at/products/littlesnitch/releasenotes6.html)。两页共用解析格式，夜间版仍不使用正式版日志。见 #2385。

转引自 recipe 注释，未复测。

VERSION SCHEME, verified against the real mounted stable bundle
(2026-08-29): the feed's `final` entry's `BundleVersion` ("7212") is
byte-identical to the installed `CFBundleVersion`, and its
`BundleShortVersionString` ("6.4.1") matches `CFBundleShortVersionString`
too — so a plain marketing compare would also work for THIS entry, but
`versionIsBuild` is used anyway to share one comparison basis with the
nightly recipe below, where the feed's short-version field does NOT
match the installed bundle.

复测 2026-09-14（UTC 2026-09-13 23:38–23:50，只读 GET）：`littlesnitch6.plist` 的 `final` 条目现在是 `BundleShortVersionString` `6.5` / `BundleVersion` `7303`，`nightly` 条目是 `6.5` / `7301`，两条都是 `InstallationMechanism` `ReplaceBundle`。

**OS 窗口（2026-09-15，#634）**：每个条目自带 `MinimumSystemVersion` / `MaximumSystemVersion`。实测 2026-09-15：`final` 6.5/7303 是 `14.0`…`27.99`，`nightly` 6.5/7301 同样 `14.0`…`27.99`；2026-08-30 那份快照里 `final` 6.4.1/7212 封顶 `26.99`、`nightly` 已是 `27.99`——即 macOS 27 发布到厂商抬高上限之间有一个窗口，而 VendorProbe 那时两个界都不看，27 的 Mac 会被告知封顶在 26.99 的 stable 是最新。两条 recipe 现在都用 `minimumSystemVersionPattern` / `maximumSystemVersionPattern` 从**自己的条目**里读窗口（不钉在 recipe 里：上限两周内自己从 26.99 挪到了 27.99），窗口外按 `.notApplicable` 分类（不红、不重试），判据与 Sparkle 的 `usableItems` 同为 `OSWindowRefusal.evaluate`。2026-09-15 起（#634 part 3）被拒版本若比已装副本新，行显示「Not for this macOS yet」及上限；已装副本就是或新于被拒版本时，照旧当作没有来源回答。2026-08-29 的响应体保留在 `Tests/LittleSnitchFeedFixture.swift`，因为线上 feed 已经不再呈现那个缺口。

### Recipes/at-obdev-littlesnitch.swift — nightly VendorProbe（同一 feed 的 `nightly` 条目）

转引自 recipe 注释，未复测。

Little Snitch, NIGHTLY channel — same bundle id, no separate cask
`auto_updates` quirk to work around (the nightly cask is ALSO
`auto_updates: true`), and no in-app preference toggle: the stable
6.4.1 bundle carries zero "nightly" strings anywhere (grepped the
whole mounted `.app`, 2026-08-29). A Nightly install is a completely
separate download (`little-snitch@nightly` cask, which
`conflicts_with` the stable cask) that happens to keep the SAME bundle
id — confirmed both from the nightly cask's own `uninstall quit:
"at.obdev.littlesnitch"` line and directly, by mounting the
6.5-nightly-(7301) dmg and reading its Info.plist.

CHANNEL SIGNAL: unlike every other same-bundle-id app in this
registry, Object Development bakes the channel word straight into the
installed `CFBundleShortVersionString` itself — "6.5 nightly (7301)",
confirmed against the real mounted nightly bundle (not just the feed).

No `changelogURL`: obdev's public release-notes page
(`releasenotes6.html`, used above) covers stable only — it has no
mention of "nightly" anywhere (checked 2026-08-29) — and the per-build
notes endpoint the feed points at
(`releasenotes-legacy-swu.php?version=<build>`) is pinned to whichever
build this comment was written against, which would go stale the next
nightly ships.

**两个 nightly 周期之间（2026-10-03，#861 / #862）**：`littlesnitch6.plist` 只剩一条 `final`
6.5/7303（1288 字节），`nightly` 条目整条消失；`obdev.at/littlesnitch/download-nightly.html`
302 → `products/littlesnitch/download-nightly.html` 302 → `products/littlesnitch/download.html`
（页面只给 6.5 正式版），Homebrew `little-snitch@nightly` 仍写着 6.5,7301，但它的
`LittleSnitch-6.5-nightly-(7301).dmg` 已 404。修复前 sweep 连续 29+ 次：nightly 报
`versionPatternNoMatch`，stable 解析出 6.5 但报 `entryPatternNoMatch`（`highestVersionEntry`
当时把"只有一条记录"当作回退）。响应体原样存为 `Tests/LittleSnitchFeedFixture.swift` 的
`body20261003`。

### Recipes/at-obdev-littlesnitch.swift — stable ChangelogRecipe（`releasenotes6.html`）

实测 2026-10-10（只读 GET，curl 与生产解析器 `ChangelogService.loadDiagnostic` 各一次）：200，25010 字节，
20 个条目，最新 `6.5`（September 8, 2026，13 条，小标题 Improvements / Bug Fixes），最旧 `6`（May 21, 2024）。
同日 `verify/baseline.json` 的 `vendor:at.obdev.littlesnitch:stable` 为 `6.5`，与最新条目一致。页面全文
`nightly`/`beta`/`preview` 出现 0 次。`6.4` 一条含 27 个 `<h5>` 子标题之一（`macOS 26 Tahoe` 等），
所以小标题读 `<h4>` 和 `<h5>`。nightly 副本查不到 recipe（`recipe(forBundleID:channel: .nightly)` 为 nil）。
