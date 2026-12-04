# WorkBuddy（国内站）

审计 2026-08-27。WorkBuddy 是**两个 app**，不是一个 app 的两个 channel：本文档是国内站
`com.tencent.workbuddy.mac`（5.3.14 及以前是 `com.workbuddy.workbuddy`，见「历史与实测」的 Bundle ID 迁移一节），国际站 `com.workbuddy.workbuddy-ai` 见
[com-workbuddy-workbuddy-ai.md](com-workbuddy-workbuddy-ai.md)。两站共用的部分（updater 代码、
更新端点与三个陷阱、changelog 页面标记、一键安装的闸、验证方法）只写在这一份里。

## 基本信息

| | 国内站 |
|---|---|
| Bundle ID | `com.tencent.workbuddy.mac`（5.5.4 起；5.3.14 及以前 `com.workbuddy.workbuddy`，由 `BundleIDMigration` 接住） |
| App 名 | WorkBuddy.app |
| URL scheme | `workbuddy` |
| 官网 | https://www.workbuddy.cn |
| 观测版本 | 5.3.14 |
| Team ID | `FN2V63AD2J` — Tencent Technology (Shanghai) Company Limited（与国际站同一个） |
| 自更新机制 | 自研（Electron + `electron.net.fetch`，非 electron-updater，无 `app-update.yml`，无 Sparkle） |

两个包的 updater 代码**逐字节相同**；分流完全靠 build 时烤进 product config 的
`endpoint`（`getUpdateBaseUrl()` 就是读它）。因此**唯一**把安装引到自己那条轨道
上的东西是 bundle id —— 而 bundle id 正是 recipe 的查找键，两条轨道天然不可能串。

## 覆盖矩阵

> ✓ = 已接入  ○ = 可接入(未实现)  ✗ = 已调查不可行  — = 不适用

| | Sparkle | Homebrew | MAS | GitHub | VendorProbe |
|---|---|---|---|---|---|
| **stable（国内站）** | — | ○ | — | — | ✓ 一键 |

当前生效源：**VendorProbe**（`SUFeedURL` 不存在、非 MAS、无公开 GitHub 发布）。

**Homebrew 是 ○ 不是 —**（更正 2026-09-18）：本行原来写 `—` + 「无 cask」，是错的。
cask `workbuddy-cn` 存在，当天版本 `5.5.6.38337834-5f969292`，正是我们该读到的那个数。
它没有进 brew 交叉检查，是因为**键对不上**：`HomebrewCaskCatalog` 按 cask 的
`uninstall quit:` 建 bundle id 索引，`workbuddy-cn` 写的是 `com.tencent.workbuddy.mac`，
而本 app 的 bundle id 是 `com.workbuddy.workbuddy`（对真实 bundle 跑 `channel-verify` 核过，
2026-08-27，以我们的为准）〔更正 2026-10-07：「以我们的为准」错了。08-27 核的是 5.3.14，当时确实是旧 id；厂商随后把 id 改成了 cask 写的那个，见「历史与实测」的 Bundle ID 迁移一节〕。`auto_updates` 未设（`formulae.brew.sh` 的 JSON 里为 null），
所以 `Verify.brewComplaint` 的 `!cask.autoUpdates` 那一关不拦它——键修好这道闸就能用。见 #743。

**键已修（2026-09-18，#743）**：`Verify.liveCasks` 在 bundle id 查不到 cask 时，改用
`<bundle id 最后一段>.app` 去查 cask 的 `app` stanza（`workbuddy.app` → `WorkBuddy.app`，
目录索引是折叠大小写的），只在结果唯一时采信。对两个交叉检查注册表的全部 228 个 bundle id
（138 个 vendor probe + 90 条 GitHub rule，无重叠）实测：88 个按 id 命中，另有 39 个按文件名
命中（39% → 55%）；拿真 `brewComplaint` 跑一遍 259 条有 baseline 版本的 recipe/rule，
只多出两条投诉，就是本 app 的 arm64/x64 两行。投诉句尾会注明「matched on the app
filename」——这是**猜**出来的键，不是 cask 自己声明的。

最后一段是**限定词**时不生成文件名：228 个里有 52 个长这样（`bot.cline.app` → `app.app`），
跨十种词尾——`desktop`×16、`app`×16、`beta`×5、`mac`×5、`nightly`×3、`dev`×2、`client`×2、
`canary`/`macos`/`preview` 各 1。今天没 cask 叫这些名字纯属运气。渠道那五个直接取
`ReleaseChannel.allCases`，不手抄；另外五个是手写的，其中 `macos` 只有一个 bundle id 撑着
（`com.raycast.macos`），是最容易被当成冗余删掉的那个；`client` 有两个
（`com.spotify.client`、`com.windscribe.client`）。这些 id 在测试里按名字钉住，删了会红。

## Channel 详情

| Channel | Bundle ID | 独立/共享 | 检测信号 | 门控方式 | 状态 |
|---|---|---|---|---|---|
| stable | `com.tencent.workbuddy.mac`（旧 `com.workbuddy.workbuddy`） | 独立 | — | — | ✓ |

**没有非 stable channel。** 两个 bundle 里都不存在 `KSChannelID`、`RemotingName`、
可读的 `package.json` channel 字段或任何偏好键；`ReleaseChannel.detect()` 对两者都
判 stable，与实际相符。"国际站 / 国内站"是**发布站点**这条轴，不是质量轨道那条轴，
不应该被建模成 channel —— 建成 channel 反而会给出一个能把一站的包投给另一站安装的
路径，而现在这条路径不存在。

## 更新检测

端点就是 app 自己的 `AbstractUpdateService` 调的那个：

```
<base>/v2/update?platform=workbuddy-{os}-{arch}&version=<已装版本>
```

`<base>` 默认 `https://copilot.tencent.com`（与 `www.workbuddy.cn` 应答一致）。
无鉴权：app 会追加的 `x-user-id` / `x-tenant-id` 是可选的，recipe 两个都不发。

响应（2026-08-27 实测，国际站 arm64）：

```json
{"version":"5.4.2.36857725",
 "url":"https://codebuddy-1328495429.cos.accelerate.myqcloud.com/workbuddy/saas/darwin-arm64/WorkBuddy-darwin-arm64-5.4.2.36857725-d74591c4.zip",
 "productVersion":"5.4.2.36857725",
 "sha256hash":"5d28d2b0…","timestamp":1787580925,
 "hash":"","name":"","supportsFastUpdate":false}
```

### 陷阱一：这是「我该更新吗」而不是「最新是多少」

把你**已经在跑的版本**传进去，端点回 **204 No Content**（实测：国内站传 5.3.14 →
204，国际站传 5.4.2 → 204）。照搬会让探针恰好在"应该说已是最新"的时候变哑。
所以 recipe 的 URL 里**不带 `version` 参数**：不带就回 200 + 最新版，既绕开 204，
也不会钉在升级链的某一跳上。

更正 2026-09-18（#737、#738）：这一节原来写的是「把 `version=0.0.0` 钉死，才把它
变成一个 latest 查询」。**钉 `0.0.0` 是错的**，而且国内站这两条 recipe 就是因此静默
错了两个发布。`/v2/update` 回的不是最新版，是**升级链上的下一跳**：比所有发布都旧的
版本（`0.0.0` / `1.0.0` / `5.0.0`）拿到的是中间跳，不是链尾。钉的时候第一跳恰好就是
最新版，所以当初读对了；厂商在上面加了发布之后，两站 × 两架构四条 recipe 全部冻在
第一跳上。国内站两条那一跳的产物还在 CDN 上，于是一路绿着停在 `5.3.14`，而同一个
app 的 changelog recipe 在同一份 `verify/baseline.json` 里、隔几行写着 `5.5.6`
——两行的交叉检查是单向的，只管 changelog 落后于 probe 的那一侧（详见本文末节与 #743）。国际站两条被发现，只是因为
那一跳的产物后来被删了、报出 404，**不是因为版本错**。完整的实测表（六个 `version`
取值 × `productVersion`）见 [com-workbuddy-workbuddy-ai.md](com-workbuddy-workbuddy-ai.md)
的「历史与实测」，两站 recipe 同一个工厂出的，那一条对国内站同样成立：不带 `version`
时国内站两架构当天都回 `5.5.6.38337834`（200，非 204）。

### 陷阱二：版本方案（幻影更新）

端点报四段 `5.4.2.36857725`，最后一段是 build 计数器，**在已装 bundle 里哪儿都
没有** —— `CFBundleShortVersionString` 和 `CFBundleVersion` 都是光秃秃的 `5.4.2`。
直接比原值等于 `36857725 > (无)`，是那种永远清不掉的幻影更新。

`versionIsBuild` 在这里是**错的解**：那个计数器也不是 app 的 `CFBundleVersion`。
正解是正则只捕前三段、第四段匹配后丢弃。代价要明说：**vendor 只动 build 计数器的
重新出包，我们看不见。** 第四段写成可选，是为了 vendor 哪天退回三段式时不会静默失配。

### 陷阱三：架构

端点两个架构都服务，且目前对两者回同一个版本 —— 但它给回的 `url` 是分架构的
（`/darwin-arm64/…` vs `/darwin-x64/…`）。所以每站注册**两条 recipe**，用 `hostRequirement` 分流
（Raycast v1/v2 的形状），任一台 Mac 上恰好一条合格；install 正则再各自钉死自己的
`darwin-<arch>` 路径，这样即便端点哪天开始无视 `platform` 参数，也解析不出另一架构
的产物。

更正 2026-09-14：这一节原来在分两条 recipe 之前还有一句「一条读 arm64 端点的 recipe 会给 Intel Mac 递一个跑不了的 zip」。DuoUpdater 只跑在 arm64 上（`App/project.yml` 的 `ARCHS: arm64`），`VendorProbeSource` 按 `HostArch.current` 丢掉宿主跑不了的 recipe，所以 x86_64 那条在任何 DuoUpdater 宿主上都不会被用到，那句删了。「目前对两者回同一个版本」2026-09-14 复测两站仍成立。recipe 注释的同一处更正见 [com-workbuddy-workbuddy-ai.md](com-workbuddy-workbuddy-ai.md) 的「历史与实测」。

## Changelog

| | URL | 状态 |
|---|---|---|
| 国内站 | https://www.codebuddy.cn/docs/workbuddy/Changelog | 200，与 5.3.14 同步 |

两个 URL 都是 app 自己链的（构建按 `isOverseas()` 分支）。**已做成原生结构化条目**
（`ChangelogRecipe`，两站各一条，共用同一个 `entryPattern`，2026-08-27）。

页面是 VitePress **服务端渲染**，条目形状：

```html
<h2 id="_5-3-14-…">5.3.14 版本发布 🚀（2026-08-17） <a class="header-anchor"…></a></h2>
<ul><li>新增 …</li><li>优化 …</li></ul>
```

两个坑写在 recipe 注释里，这里只点名：

1. **国内站日期外面的括号大多是全角（）**，但并不统一：2026-10-03 实测 72 条带日期的标题里
   58 条全角、14 条半角（5.1.0 至 4.8.0 之间混用，5.1.0 在前 40 条里）。浏览器里看跟半角几乎没区别。
   国际站原来也是全角，2026-10 改版后成了半角——正则两种都接（#913）。
2. **版本与列表之间必须用 tempered dot**，不能用 `.*?`。惰性间隔在第一个 `</h2>`
   后面没跟列表时**仍会回溯**过去、绑到下一条 release 的列表上——于是一个
   "coming soon" 空标题会吞掉最新版的条目**连同它的标题**，笔记挂到错版本上、
   真条目直接消失。真实页面上实测：朴素正则把 `[5.3.14, 5.3.13]` 变成
   `[9.9.9, 5.3.13]`。

解析结果（2026-08-27 实测）：CN 站 58 条（最新 5.3.14，14 个条目）。2026-10-03 复测 74 条（最新 5.6.2）。
国际站页面改版成带 `[New]`/`[Fixed]` 标签的多段列表，条数也少，见[国际站文档](com-workbuddy-workbuddy-ai.md)的 Changelog 一节。

## 一键安装

- 状态：**支持**（检测 + 一键，两站均是）
- 格式：国内站装**端点 JSON 的 `url` 指向的 `.zip`**（2026-10-14 起；见「历史与实测」）。国际站仍装 `.dmg`：
  端点 JSON 的 `url`（一个 `.zip`）把扩展名换成 `.dmg`（同路径同名），`sha256hash` 描述的是这个 dmg（见下「校验」）。
  （国际站 dmg 自 2026-10-07 起；国内站 2026-10-07 至 5.7.7 都是 dmg，之前装 zip）
- 签名闸：Team `FN2V63AD2J`，两站同一个，与已装包一致 → `VendorInstaller` 放行
- **install 正则钉死各自的下载 host**（intl `download.codebuddy.ai`（之前 `codebuddy-1328495429.cos.accelerate.myqcloud.com`，2026-10-19 发现已换），
  CN `download.codebuddy.cn`）：两站的产物**路径完全相同**（`/workbuddy/saas/darwin-<arch>/`），
  host 是解析结果里唯一能说明"这包来自哪一站"的东西。不钉的话，一次改错 host 的编辑、
  或 vendor 把一站的 `/v2/update` 指到另一站 CDN，就会让一键把国际版悄悄换成国内版 ——
  而且下游一个都拦不住：同厂商、同 Team、真正的公证包，签名闸看不出来，
  `ChannelProofRegistry` 又只管非 stable。钉死之后同样的情况变成**响亮失败**
  （`installURLUnresolved`，夜扫 `duo verify` 会报）。守卫见 `noRecipeResolvesTheOtherSitesArtifact`
- 校验：`sha256hash`（hex SHA-256，`checksumFormat: .sha256Hex`），在签名闸之前核对，核对的是**一键要装的那个文件**。
  国内站：`sha256hash` 是 `url` 那个 `.zip` 的摘要（2026-10-14 实测，5.8.2，两架构）。国际站：是同路径 `.dmg` 的
  （2026-10-07 实测，5.6.2；2026-10-14 复测 5.7.6 仍是）。两站的 recipe 因此各自决定装哪个文件（`workBuddyRecipe` 的 `installsZip`）。
  规则不变：摘要与要装的文件对不上 → `checksumMismatch`，不回退到另一个文件。
  厂商哪天不发 dmg → 地址照样拼得出来但 404（夜扫 `duo verify` HEAD 它，报 `installURLNotFound`）；改成给 zip 算摘要 → `checksumMismatch`。都不会不校验就装

## 已知问题

- 只动 build 计数器的重新出包检测不到（见陷阱二）——已知代价，不是缺陷。
- x64 那两条 recipe 的产物：2026-10-07 下载挂载过 dmg（x86_64、Team 一致、摘要相等），但没在 Intel 机器上跑过一键；
  跨架构不误取由单测守着（复验方法见下文「如何复验」）。
- 国内站从 5.5.4 起 bundle id 是 `com.tencent.workbuddy.mac`：recipe 已改键，旧 id 的拷贝由 `BundleIDMigration` 接住（2026-10-07，见「历史与实测」）。厂商自己的迁移在 app 里怎么触发、是否搬偏好设置，没核实。

## 验证

```sh
swift run --package-path application-test channel-verify <WorkBuddy DMG>   # 两站真实 bundle 均 ✓
duo verify --only workbuddy                                                # 4 vendor probes ✓ 4 ⚠ 0 ✗ 0
```

实证记录见下文「如何复验」；
回归测试见 `DuoUpdaterCore/Tests/DuoUpdaterCoreTests/WorkBuddyProbeRecipeTests.swift`
（从 registry 推导，12 条）。

## 建议下一步

无。两站的检测与一键都已接入并验证。若将来 vendor 的 changelog 页值得原生条目化，
再走 `/fragile-recipe WorkBuddy`（Changelog 路径）。

## 如何复验

`channel-verify` 对**真实 bundle** 跑生产 `ReleaseChannel.detect()` + `VendorProbeSource`（不是重实现）。原始验证 2026-08-27。

```sh
swift run --package-path application-test channel-verify <WorkBuddy DMG>
duo verify --only workbuddy      # 4 vendor probes ✓ 4  ⚠ 0  ✗ 0
```

## 历史与实测

从 recipe 注释迁出（2026-09-14）。正文逐字，只去掉了行首 `// `；每组标明出处。

### Recipes/com-workbuddy-workbuddy.swift — 国内站 ChangelogRecipe（没有日期的旧条目）

转引自 recipe 注释，未复测。整段原文；代码里只把「19 of」换成了「some of」。原句没写日期，引入它的提交是 `577ce43d`（2026-08-27）。

The heading text between version and date varies by era — "版本发布 🚀",
"Lanched 🚀" (the vendor's own typo), or nothing at all on the oldest
entries — so the pattern skips anything that is not a tag or a paren
rather than trying to enumerate the variants. The date group is optional
for the same reason: 19 of the CN page's older entries have no date.

### Recipes/com-workbuddy-workbuddy.swift — 国内站 ChangelogRecipe（`</h2>\s*<ul>` 相邻的代价）

转引自 recipe 注释，未复测。整段原文；代码里留下的是结论（最旧的一批国内站条目用另一种标记所以解析不到，但 `maxEntries` 是 40、能解析的远不止 40，所以不花钱），「17 oldest」「newest 58」和 2026-08-27 对两页的核对搬到这里。

`</h2>\s*<ul>` adjacency is deliberate: it is what keeps a heading whose
notes are laid out some other way from swallowing the NEXT release's
list. It costs the 17 oldest CN entries (4.5.0–4.7.5, which use a
different markup), and that is free — `maxEntries` stops at 40 and the
newest 58 all parse. Verified against both live pages 2026-08-27: CN 58
entries, newest 5.3.14 with 14 items; intl 2 entries, newest 5.2.7.

复测 2026-09-14：见本节最后一组。

### Recipes/com-workbuddy-workbuddy.swift — 国内站 ChangelogRecipe（国际站页面本来就只有两条）

转引自 recipe 注释，未复测。整段原文；代码里留下的是结论（国际站页面停在 5.2.7——`acknowledgedStaleEntry` 点名的就是它——而它自己的端点已经发了更新的版本，when checked 2026-08-27、2026-08-28、2026-09-14；国内站同一正则解出几十条），国际站的条数 2、端点版本 5.4.2 和国内站条数 58 搬到这里。

The intl page IS that short: it carries two entries and stops at 5.2.7
(2026-07-17) while its own endpoint ships 5.4.2. A future reader finding
"only 2 entries" has found the vendor's page, not a broken recipe — the
CN page, parsed by the identical pattern, returns 58.

### Recipes/com-workbuddy-workbuddy.swift — 国内站 ChangelogRecipe（国际站的 `acknowledgedStaleEntry`）

转引自 recipe 注释，未复测。整段原文；代码里留下的是结论（`duo verify` 拿 5.2.7 比更新的探测版本、判「recipe degraded」且永远清不掉；确认项点名 5.2.7 而不是关掉检查），5.4.2 和 2026-08-28 的复查搬到这里。

That is also why the intl recipe carries `acknowledgedStaleEntry`
(issue #88). `duo verify` reads 5.2.7 against a detected 5.4.2, calls it
a whole release behind, and files "recipe degraded" — a complaint that
can never clear, because there is nothing on our side to fix. Re-checked
live 2026-08-28: intl still 2 entries topping out at 5.2.7, CN still
parsing, newest 5.3.14 (2026-08-17). The acknowledgement names 5.2.7
rather than switching the check off, so the day the pattern slips to an
older section — or the vendor finally publishes — the sweep speaks up
again.

复测 2026-09-14（11:03 UTC，只读 GET，按 `ChangelogRecipeRegistry.workBuddyEntryPattern` 在 Python 里用 DOTALL 复算）：`www.workbuddy.cn/docs/workbuddy/Changelog` 164,156 B，89 个版本标题，其中 19 个没有括号日期，解析出 72 条，最新 5.5.6（2026-09-10），最旧解析到 4.8.0；`www.workbuddy.ai/docs/workbuddy/Changelog` 33,162 B，解析出 2 条，最新 5.2.7（2026-07-17），另一条 5.2.3。同时 `/v2/update?platform=workbuddy-darwin-{arm64,x64}&version=0.0.0`：国际站两个架构都回 `5.5.2.37849279`，国内站两个架构都回 `5.3.14.36279234`。

## 为什么国内站这一对没人发现（2026-09-18）

机制和改法见上面「陷阱一」的更正块。这里只补一条**给下次用的**观察。

证据本来就摆在这份文件里：上面 2026-09-14 那次复测，同一段话里同时记下了
「国内站 changelog 最新 5.5.6」和「国内站 `/v2/update?…&version=0.0.0` 回 5.3.14」
两个数字，没有人把它们放在一起看。`verify/baseline.json` 里也一样——
`changelog:com.workbuddy.workbuddy:-` 的 `lastGoodVersion` 是 `5.5.6`，
`vendor:com.workbuddy.workbuddy:stable:{arm64,x64}` 是 `5.3.14`，相隔几行。

**教训（比这个 app 本身更值得记）**：probe↔changelog 的交叉检查是**存在**的
（`Verify.changelogLagComplaint`），这两个数字当时也确实同时在它手上——两行的 `lastGoodAt`
同为 `2026-09-17T20:25:48Z`，同一轮扫描。它没响，是因为它**单向**：只在 changelog
**落后于** probe 时报「notes 落后了」。这里方向反过来，changelog 5.5.6 领先 probe 5.3.14，
而这恰恰是探针冻住时该有的样子——没人看那一侧。

**第二道闸也瞎了，而且是另一个原因。** `Verify.brewComplaint` 专门抓「cask 领先我们一个发布 =
厂商发了、我们的 recipe 没看见」，国际站那两条它确实报了。#737／#738 的 issue 正文里那一句是
「Homebrew's cask `workbuddy-ai` is at 5.5.2.37849279-910352f0 while this recipe reads 5.3.14
— the probe may be stuck on a stale element」——**句子到 `5.3.14` 并没有结束**，
`Verify.swift` 还会接上后半截（更正 2026-09-18：本节原先把前半截写成「完整的一句」，是错的）。
`verify/baseline.json` 里只留被截断的 `Homebrew's cask \`workbuddy-ai\` is at 5.5`，
因为 `lastSignature` 本来就是截断存的。
国内站没报，**不是因为没有 cask**——`workbuddy-cn` 一直存在，而且 2026-09-18 查到的版本正是
`5.5.6.38337834`，就是我们该读到的那个数。它没报是因为**键对不上**：brew 那张表的 bundle id
取自 cask 的 `uninstall quit:`，`workbuddy-cn` 写的是 `com.tencent.workbuddy.mac`，
而本 recipe 的 bundle id 是 `com.workbuddy.workbuddy`（2026-08-27 对真实 bundle 跑
`channel-verify` 核过，以我们的为准）。键不匹配 → 这条 app 在 brew 交叉检查里根本不存在。〔更正 2026-10-07：cask 是对的，厂商在 5.3.14 之后改了 id；recipe 现在键在 `com.tencent.workbuddy.mac` 上，按 id 就能对上 cask。〕

于是两边的差别是：国际站那一对**三个信号都响了**（404、版本倒退、brew 领先），
国内站这一对**一个都没响**——方向不对的交叉检查 + 键对不上的 brew 检查。

所以结论不是「没有交叉检查」，而是「两道闸各瞎了一半」。反向检查不能照抄着反过来写：
在**已提交的** `verify/baseline.json` 上（56 个 bundle id 两种行都有，限定
`lastGoodVersion` 以数字开头——`Verify.swift` 那条 `guard entry.first?.isNumber` 是
major.minor 比较的前提——后是 50 个），按「该 app 的 changelog 读数在 major.minor 上
高于它**每一条** probe 行」这条规则筛，**用生产的 `VersionComparator` 跑**，命中 4 个：

| app | changelog | probe | 真 bug？ | 若要排除，需要哪一类判据 |
|---|---|---|---|---|
| `com.workbuddy.workbuddy` | 5.5.6 | 5.3.14 / 5.3.14 | ✅ 就是本条 | — |
| `com.anthropic.claudefordesktop` | 2.2553.0 | 2.110.1 / 1.46388.3 | ❌ | 两套 build 命名空间 |
| `md.obsidian` | 1.14.2 | 1.13.7 | ❌ | 页面混入了另一条轨的条目（insider；brew 也是 1.13.7） |
| `org.mozilla.thunderbirdbeta` | 157.0beta | 157.0b2 | ❌ | **同一个版本的不同写法** |

四分之一是真 bug。所以反向检查至少要能分辨上面这**三**类。

**更正 2026-09-18（两次，记全）**：本段最早写「5 个」并点名 Thunderbird 与 Thunderbird Beta，
那是拿 changelog 去比**任取一条** probe 行（多渠道 app 行顺序不定）造成的；改成「高于每一条」后
`org.mozilla.thunderbird` 确实不再命中（它的 stable 行就是 156.0，与 changelog 相等）。
但随后我把「5 个」改成「3 个」、并顺手把「同一个版本的不同写法」从判据清单里删掉，**也是错的**：
`org.mozilla.thunderbirdbeta` 只有**一条** probe 行，对它而言「任取一条」和「每一条」是同一条规则，
换规则根本不可能让它消失。它当时之所以从我的统计里消失，是因为我用 Python 近似了
`VersionComparator`——那个近似把 `0beta` 和 `0b2` 都截成 `0`，于是判成相等。
生产的比较器不是这么算的：`majorMinor` 留下 `157.0beta` 与 `157.0b2`，
分词成 `[157, 0, "beta"]` 与 `[157, 0, "b", 2]`，第三段按文本比 `"beta" > "b"`，`isNewer` 为真。
上表是直接调用生产 `VersionComparator` 重算的结果。

教训：**分析脚本里不要用另一套语言近似生产比较器**。要判「生产会不会报」，就得让生产的代码去判。

### 两道闸都修了（2026-09-18，#743）

**方向**：`Verify.changelogLeadsProbeComplaint` 是反过来的那一半——changelog 读数高于该 app
**每一条** probe 行时报「探针可能冻在某个旧元素上」。上面三类判据分别落在：

- **两套 build 命名空间** → 同一个 channel 内部的 probe 行彼此在 major.minor 上不一致，
  就整个 app 跳过（Claude 的 GA 与 Squirrel rollout 都是 `.stable`，一个 2.x 一个 1.x）。
  跨 channel 的不一致是正常的，由「高于每一条」自己消化。
- **另一条轨的条目** → `ChangelogRecipe.carriesOtherTrainEntries`，已给 `md.obsidian` 打上。
- **同一版本的不同写法** → `Verify.numericMajorMinor`，每段在第一个非数字处截断，
  `157.0beta` 与 `157.0b2` 都变成 `157.0`。

把这个函数跑在**已提交的** baseline 上：命中恰好 1 个，就是 `com.workbuddy.workbuddy`；
逐个关掉三条判据，各自恰好多出它对应的那一个（关掉命名空间那条要用 `2095a06c` 的 baseline，
HEAD 上 Claude 的 GA 行已经追上 changelog，这个 case 已经不成立了）。

**键**：见上「键已修」。两道闸现在各自都能单独抓住本 app 这一对。

### `sha256hash` 是 dmg 的摘要，不是 zip 的（2026-10-07）

#1016 让 `checksumFormat: .sha256Hex` 可用后，试过把 `sha256hash` 接进一键，下载字节对不上，**没接**。

实测（生产 `VendorProbeSource.probeDiagnostic` 解析出的 zip，下载后 `shasum -a 256`；dmg 为同路径把 `.zip` 换成
`.dmg` 的兄弟）：

| 站 / 架构 | 版本 | `sha256hash` | zip 实算 | dmg 实算 |
|---|---|---|---|---|
| CN arm64 | 5.7.6.40409493 | `97fa56af…` | `82ae0de8…`（426,945,593 B） | `97fa56af…`（357,195,805 B） |
| CN x64 | 5.7.6.40409493 | `412b9e92…` | `63b90542…`（450,749,182 B） | `412b9e92…`（386,109,508 B） |
| intl arm64 | 5.6.2.39458645 | `93bcdc42…` | `57d136cd…`（497,194,365 B） | `93bcdc42…`（533,453,859 B） |
| intl x64 | 5.6.2.39458645 | `6f8a06cd…` | `463f5d42…`（509,928,471 B） | `6f8a06cd…`（548,613,077 B） |

zip 本身完好：大小等于 `content-length`，MD5 等于 COS 的 `x-cos-meta-md5`（CN arm64 `d32cbdf3…`、intl arm64
`e0aef4a6…`），`unzip -t` 无错。Homebrew cask `workbuddy-ai` 给 dmg 记的 sha256 也正是这两个 intl 值。也就是说厂商把
dmg 的摘要配在 zip 的 `url` 旁边。要用它，得把一键改成装那个 dmg（端点没声明 dmg 地址，是推断出来的），这次没做。

### 一键改装 dmg，接上 `sha256hash`（2026-10-07）

上一节的结论落地：`workBuddyRecipe` 的下载地址改成 `.bodyTemplate("{0}.dmg")`（`url` 去掉 `.zip` 再接 `.dmg`，host 与
`darwin-<arch>` 仍然钉死），`kind: .dmg`，`checksumPattern` 读同一份响应的 `sha256hash`。

- 四个组合重新下载 dmg：`shasum -a 256` 与当天端点的 `sha256hash` 逐字相等（CN arm64 `97fa56af…` 357,195,805 B、
  CN x64 `412b9e92…` 386,109,508 B、intl arm64 `93bcdc42…` 533,453,859 B、intl x64 `6f8a06cd…` 548,613,077 B）。
- dmg 没有许可协议（`hdiutil imageinfo` 的 `Software License Agreement` 为 false）；只读挂载后里面只有一个 app 加
  `Applications` 链接，`codesign --verify --deep --strict` 通过，Team `FN2V63AD2J`，架构与路径一致（arm64 / x86_64）。
- 生产路径（临时 Swift test，跑完已删）：四条 recipe 走 `VendorProbeSource.probeDiagnostic(checkingInstallURL: true)`
  对线上端点，`downloadURL` 是上面的 dmg，`expectedSHA256` 等于 `sha256hash`，`expectedSHA512` 为 nil，无 warning；
  `VendorInstaller.verifySHA256` 对下载的 dmg 通过，翻转一个字节的副本报 `checksumMismatch`。
- 真机（国际站，`make cli` 构建的 duo）：`/Applications/WorkBuddy AI.app` 5.5.2，未运行，`duo install "WorkBuddy AI" --yes --json`
  → `installed`，`bytesDownloaded` 533,453,859（即 dmg），29 s；之后 5.6.2、inode 变了、`spctl` accepted（Notarized Developer ID）、
  Team `FN2V63AD2J`，再 `duo check` 为最新。只跑了「不运行」这一轮。
- **国内站 bundle id 对不上**（已处理，见下一节）：当天下载的国内站 5.7.6，zip 和 dmg 里的 app 的 `CFBundleIdentifier` 都是
  `com.tencent.workbuddy.mac`（与 cask `workbuddy-cn` 的 `uninstall quit:` 一致），不是本 recipe 的 `com.workbuddy.workbuddy`
  （2026-08-27 对当时的真实 bundle 核过）。新装的国内站拷贝因此匹配不到这两条 recipe；旧 id 的拷贝一键到新包会被
  `SignatureVerifier` 的 bundle id 闸拒绝（未实测）。何时改的 id、旧拷贝自更新后是哪个 id，都没查。

### 更新日志停在 5.7.7：5.8.2 还没有说明（2026-10-14，#1291）

`curl -sS --compressed` 取 `https://www.workbuddy.cn/docs/workbuddy/Changelog` 与 `https://www.codebuddy.cn/docs/workbuddy/Changelog`，两份字节完全相同（178,473 B）。
`grep -o '5\.8'` 只命中 `4.5.8`（两次），`5.8.2` 为 0，`_5-8` 为 0；`<h2>` 版本标题共 97 个，最新是
`5.7.7 版本发布 🚀（2026-10-08）`，然后 `5.7.6`（2026-10-04）。5.8.2 的构建在 2026-10-12 上线，所以页面落后一个版本，
是厂商还没写说明，不是 recipe 漏匹配。recipe 没改。

### 国内站 5.8.2 起 `sha256hash` 是 zip 的摘要，一键改装 zip（2026-10-14）

现象：夜扫 `duo verify-install` 对国内站两架构都报 `install.checksum`（issues #1297、#1298，`download.codebuddy.cn`，连续两轮）。
同一端点、同一 URL 形状，但 `sha256hash` 已不再是 dmg 的摘要。

端点原始响应（`curl -sS -H 'User-Agent: Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7)' 'https://www.workbuddy.cn/v2/update?platform=workbuddy-darwin-arm64'`，x64 同）：

```
{"version":"5.8.2.41111488","url":"https://download.codebuddy.cn/workbuddy/saas/darwin-arm64/WorkBuddy-darwin-arm64-5.8.2.41111488-b8f6c953.zip","productVersion":"5.8.2.41111488","sha256hash":"af6c9f92cf5edbf1cefd4c97d9dbaf5564a7fa43e861761e29018c1422807ef9","timestamp":1791834688,"hash":"","name":"","supportsFastUpdate":false}
```

下载（`curl -sS -L -H <UA> -o …`，临时目录；未挂载、未打开、未执行）后 `shasum -a 256`：

| 文件 | sha256 | 等于 `sha256hash`？ | 大小 | 响应 `x-cos-meta-md5` = 本地 md5？ |
|---|---|---|---|---|
| arm64 `.zip`（`url` 所指） | `af6c9f92…` | **是** | 438,985,018 B | 是（`42f7808c…`） |
| arm64 `.dmg`（同路径换扩展名） | `81782539…` | 否 | 366,884,880 B | 是（`c42a954c…`） |
| x64 `.zip` | `f64eaf80…` | **是** | 463,323,865 B | 是（`10444c15…`） |
| x64 `.dmg` | `2df41894…` | 否 | 396,571,412 B | 是（`bd0629f3…`） |

- 字节稳定：arm64 zip 下载两次，`cmp` 相同（sha `af6c9f92…`）；dmg 两次 sha 相同。两个 dmg 的 `ETag` 都是 `…-350` / `…-379` 形式的分片值，与 zip 同一次发布（`Last-Modified` 2026-10-12）。
- 签名与身份（只解包 zip 到临时目录、`codesign` 只读）：`CFBundleIdentifier` `com.tencent.workbuddy.mac`、`CFBundleShortVersionString` `5.8.2`（两架构）；
  `codesign -dv` 的 `TeamIdentifier=FN2V63AD2J`，`codesign --verify --deep --strict` 退出码 0（两架构）。
- 生产路径（临时 Swift test，跑完已删）：`VendorInstaller.verifySHA256` 对 arm64 zip 与 `af6c9f92…` 通过，对 x64 zip 通过（`f64eaf80…`）；
  对 arm64 dmg、x64 dmg 均报 `checksumMismatch`；arm64 zip 对 x64 摘要报 `checksumMismatch`。
- 结论：厂商的清单自洽（`url` 与 `sha256hash` 指向同一个 zip），我们的代码假设「`sha256hash` 是同路径 dmg 的摘要」在 5.8.2 上不成立。
  这是我们这边的 recipe 把摘要配错了文件，不是厂商端点坏了，也不是 CDN 两地不一致（只测了一个节点，见下「未验证」）。
  2026-10-07 的实测（5.7.6，见上）当时摘要确实是 dmg 的，所以字段含义是在 5.7.6 与 5.8.2 之间变的，或在 5.8.2 上才这样；我们没有 5.7.7 的清单可对。
- 修法：国内站两条 recipe 改为装 `url` 所指的 zip（`workBuddyRecipe(…, installsZip: true)`，`kind: .zip`），摘要不变。
  国际站不动：2026-10-14 复测 5.7.6 的 `sha256hash` 仍等于两架构的 dmg（zip 不等），见下表。
  没有选「两个文件都试」：摘要只能对上一个，回退到另一个文件等于放宽校验。
- 国际站对照（`https://www.workbuddy.ai/v2/update?platform=workbuddy-darwin-<arch>`，5.7.6.40488862，2026-10-14）：
  `sha256hash` arm64 `d7c7651c…`、x64 `6fae926e…`；它们分别等于两架构 dmg 的 `shasum -a 256`（`d7c7651c…`、`6fae926e…`），不等于 zip（`3e35600e…`、`172865eb…`）。
  所以国际站目前仍对，recipe 不改。这是 **未来可能同样变** 的同一风险：它哪天也把摘要挪到 zip，一键会以 `checksumMismatch` 失败，不会装错。
- 真机（国内站，`make cli` 构建的 duo，437ed0c3）：`duo verify-install --only com.tencent.workbuddy.mac` 两架构都 ✓
  （arm64 439.0 MB、x64 463.3 MB，`com.tencent.workbuddy.mac` / `FN2V63AD2J`）；`/Applications/WorkBuddy.app` 5.7.6，未运行，
  `duo install /Applications/WorkBuddy.app --yes --json` → `installed`，`bytesDownloaded` 438,985,018（即 arm64 zip）；
  之后 5.8.2、inode 变了、`codesign --verify --deep --strict` 通过、`spctl` accepted（Notarized Developer ID）、Team `FN2V63AD2J`、无 quarantine。
  只跑了「不运行」这一轮，没在 Intel 机器上跑 x64 一键。
- 未验证：为什么厂商改了字段，没有可查的说明；5.8.2 的 dmg 内容没检查（只读 hdiutil 也没跑，按要求不挂载）；多个 CDN 节点的一致性只在同一 host 上比过两次。

### Bundle ID 迁移：`com.workbuddy.workbuddy` → `com.tencent.workbuddy.mac`（2026-10-07）

**事实**（HTTP Range 只读 CDN 上各版本 zip 里的 `WorkBuddy.app/Contents/Info.plist`，不下整包）：

| 国内站版本 | CDN `last-modified` | `CFBundleIdentifier` |
|---|---|---|
| 5.3.14.36279234 | 2026-08-17 | `com.workbuddy.workbuddy` |
| 5.5.4.38151288 | 2026-09-16 | `com.tencent.workbuddy.mac` |
| 5.5.6.38337834 | 2026-09-21 | `com.tencent.workbuddy.mac` |
| 5.6.2.39298511 | 2026-09-21 | `com.tencent.workbuddy.mac` |
| 5.7.6.40409493 | 2026-10-04 | `com.tencent.workbuddy.mac` |

两者之间的版本地址带拼不出的后缀（拿国际站同版本的后缀去拼是 404），所以切换发生在哪一版没定位到，只知道 5.3.14 < 切换 ≤ 5.5.4。
国际站没改：5.4.2、5.6.2 都是 `com.workbuddy.workbuddy-ai`。cask `workbuddy-cn` 从收录的第一版（5.5.4，2026-09-11）起就写新 id。

**是厂商有意迁移**：
- 国内站 changelog 5.1.0（2026-06-13）：「新增 macOS Bundle ID 迁移更新器，老版本可平滑升级」。
- 5.5.4 起包里多了 `Contents/Frameworks/WorkBuddy Legacy Auto Launch Cleaner.app`，它自己签的是**旧** id `com.workbuddy.workbuddy`，二进制里有
  `legacyBundleId`、`currentBundleId`、`writeMigrationMarker` 和 `SMAppService`——登录项挂在注册它的 id 下，新 id 的 app 动不了，所以用一个旧 id 的小程序去注销。
- 新包的 `sandbox-config.json` 里 app group、FileProvider、NetworkExtension 都在 `com.tencent.workbuddy.mac.*` 下。为什么改名厂商没写；统一到 `com.tencent.*` 是**猜测**。
- 厂商端点对 `version=5.3.14` 及以上直接给 5.7.6，更旧的先给 5.3.14 当跳板。

**我们的处理**：recipe 改键 `com.tencent.workbuddy.mac`（家族文件、golden、本文档随之改名），`BundleIDMigration` 登记这条改名
（Team `FN2V63AD2J`，`lastFromVersion` 5.3.14，`firstToVersion` 5.5.4）。旧 id、版本低于 5.5.4 的拷贝按新 id 找 recipe；一键时 bundle id 闸只放行
登记的这一个方向、这个 Team；找运行中的进程时两个 id 都查（仍按路径过滤）。

**真机**（`make cli` 构建的 duo；5.3.14 来自 CDN，签名 `com.workbuddy.workbuddy` / `FN2V63AD2J`，`codesign --verify --deep --strict` 通过）：
- 不运行：`duo check` → `5.3.14 → 5.7.6 [Vendor, in-place]`；`duo install --yes --json` → `installed`，17 s（这几轮跑在合入上一节的 dmg 改动之前，装的是 zip）；之后 `com.tencent.workbuddy.mac` 5.7.6、inode 变了、`spctl` accepted、再 check 为最新。
- 运行中：启动 5.3.14，它自己的迁移更新器把 5.7.6 下到 `~/Library/Caches/com.workbuddy.workbuddy.BundleMigration/{downloads,extracted}`。`duo install` 成功换包；
  **此时 `duo restart` 报 "not running"，而旧进程有 5 个**——进程是旧 id，盘上已是新 id，`AppRestarter.runningInstances` 只按新 id 查。修成连同配对 id 一起查后，
  同一状态下 `duo restart` → `restarted`，新进程以 `com.tencent.workbuddy.mac` 运行（`lsappinfo`），之后 15 s 盘上版本与 inode 不变。
- 换包后新 app 首次启动：生成 `com.tencent.workbuddy.mac.plist`，旧的 `com.workbuddy.workbuddy.plist`（只有几个统计键）原样留下；
  `BundleMigration` 缓存目录被新 app 清掉。用户数据在 `Application Support/WorkBuddy`（按 app 名，不按 id），两个 id 共用。
- 厂商自己的迁移路径没对照成：5.3.14 下好 5.7.6 后，退出 app 60 s 内不换包，应该要在 app 里点触发（未验证）。所以「厂商迁移是否还搬了偏好设置」没核实；
  从上面看旧 plist 里没有用户设置。
- 两个 id 共用 `Application Support/WorkBuddy`，新 id 的实例还在跑时再开 5.3.14 会立刻退出（Electron 单实例锁，推断）。

### 2026-12-04 国内站灰度说明（#2319）

分诊时，官网在 5.12.2、5.12.1、5.12.0 标注「灰度中」。正式发布版本归档列出的最高版本是 5.11.3，ARM 与 Intel 的原有 GA 接口也给出 5.11.3。稍后的 macOS 27.2 VM 复扫读到 ARM GA 5.12.3，随后本机对 ARM 与 Intel 的原有端点复核均为 5.12.3，说明仍以标记灰度的 5.12.2 为首。保留现有探针、发布说明解析和夜扫比较规则。
