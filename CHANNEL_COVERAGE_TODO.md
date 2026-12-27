# Channel 覆盖账本

多 channel（beta/dev/canary/nightly/preview/esr/…）的覆盖全景。

> **重建 2026-06-04**（`channel-discovery` skill 试跑产出）。原文件被手动删除后从
> **代码这个权威源头**重新生成。
> - **§1 已覆盖** = 当时直接从 `VendorProbeRecipe.swift` / `GitHubReleasesSource.swift` /
>   `*Channel.swift` 提取，是当时的真实状态（非记忆）。这些表现在在
>   `DuoUpdaterCore/Sources/DuoUpdaterCore/Recipes/*.swift`，重新提取用 §2c 第 1 步的命令。
> - **§2 TODO / §3 死轨** = 结转自删除前的同日调查（2026-06-04 web 搜索 + 实测）；
>   死轨是**已否决项，不要重新调查**（`channel-discovery` 安全规则 4）。
>
> 落地任一条仍须按 `fragile-recipe` 在**真实响应**上验证，多 channel 须 `channel-verify`
> 真机跑绿才算 ✓（见 `app-audit` Phase 3¾）。两类注册位：
> **probe** = `VendorProbeRecipe`（带 `channel:`，源拒跨 channel）；
> **changelog** = `ChangelogRecipe`；**binding** = `ChannelBinding` + `<App>Channel.swift`。

---

## §1 已覆盖（从代码提取，权威）

### Pattern A — 独立 bundle id（各 channel 自带身份，最干净）

| Family | 非 stable channel → bundle id | 源 |
|---|---|---|
| **Chrome** | beta `com.google.Chrome.beta` · dev `.dev` · canary `.canary` | VendorProbe |
| **Edge** | beta `com.microsoft.edgemac.Beta` · dev `.Dev` | VendorProbe（canary 受阻，见 §2） |
| **Firefox** | dev-edition `org.mozilla.firefoxdeveloperedition`（RemotingName `firefox-dev`）· nightly `org.mozilla.nightly` | VendorProbe |
| **Thunderbird** | beta `org.mozilla.thunderbirdbeta` · nightly `org.mozilla.thunderbird-daily` | VendorProbe |
| **Warp** | preview `dev.warp.Warp-Preview` · dev `dev.warp.Warp-Dev` | VendorProbe |
| **OpenCode (Rune)** | dev `anomaly.opencode-rune`，公开唯一发行轨；版本尾缀 `-dev-N` | VendorProbe，见 [审计](docs/app-audits/anomaly-opencode-rune.md) |
| **Signal** | beta `org.whispersystems.signal-desktop-beta`（显示名 "Signal Beta"）| VendorProbe |
| **Element** | nightly `im.riot.nightly`（2026-06-04 修了误写的 `io.element.nightly`）| VendorProbe |
| **Discord** | ptb `com.hnc.DiscordPTB` · canary `com.hnc.DiscordCanary` | VendorProbe |
| **HBuilderX** | alpha `io.dcloud.HBuilderXAlpha` | VendorProbe |
| **Zed** | preview `dev.zed.Zed-Preview`（`channel: .preview`，2026-06-04 修 channel-gate 回归）| GitHub |
| **Termius** | beta `com.termius-beta.mac`（issue #91，2026-08-27）| VendorProbe |
| **Tinycast** | beta `com.tinycast.app.beta`（显示名 "Tinycast Beta"，版本串带 `-beta.N`；仅检测，自签名无 Team ID，2026-09-17）| GitHub |
| **SuperCmd** | beta `com.supercmd.SuperCmd.beta`（显示名 "SuperCmd Beta"，独立 feed `appcast-beta.xml` 由包的 `SUFeedURL` 声明，零 recipe，2026-09-17）| Sparkle |
| **Capy** | nightly `ai.capy.desktop.nightly`（显示名 "Capy Nightly"，版本串带 `-nightly.<date>.<n>`；独立 `nightly/latest-mac.yml` 由包的 `app-update.yml` 声明，零 recipe，2026-10-04）| Electron |
| **Kitten** | preview `dev.kitten.Kitten-Preview`（Zed 式：`releases/preview/latest/asset`；仅检测，ad-hoc 签名无 Team ID；stable `dev.kitten.Kitten` 轨未开放，端点 404 `release channel "stable" is not available`，2026-10-12）| VendorProbe |

### 同名独立产品

- **Disktree NSH** `com.huacnlee.disktree`（huacnlee / NSH）与 **disktree**
  `io.github.tobi.disktree`（tobi / GPUI）分别使用自己的 stable GitHub 规则。
  两者不是 ID 迁移。NSH 新增检测、结构化日志与 digest-only 原生 arm64 一键，
  VM 0.1.7→0.1.8 通过，见 [审计](docs/app-audits/com-huacnlee-disktree.md)。

### 共享 bundle id，以编译版本分流

- **Rune Player** `ci.not.rune`：Stable 与 2.x Alpha 两轨，按装机版本末段分流。GitHub 有官方 universal DMG 及结构化日志。历史同 ID 的 0.x/1.x 测试线转正到 Stable，Mac App Store 使用独立 ID。最早 `dev.10` 到 `dev.12` 的 Flutter 占位 ID 无法安全分流。见 [审计](docs/app-audits/ci-not-rune.md)。

- **Microsoft Freehand** `com.microsoft.freehand`：公开桌面版只有 Preview。0.1.2 起读取 `app.asar` 中的 `freehandUpdateChannel`，0.1.0 和 0.1.1 为早期 Preview。GitHub 提供 arm64 DMG 与结构化日志。见 [审计](docs/app-audits/com-microsoft-freehand.md)。

### 共享 bundle id，以显示名区分主发布轨与 Nightly

- **T3 Code**：`com.t3tools.t3code`。主发布序列的历史名称为 Alpha，当前真包为
  Beta；alpha / beta 各有 channel-gated GitHub rule，均只收纯数字 tag 与 arm64
  DMG。Nightly 保留完整日期/序号；Preview / desktop-preview 仍未覆盖。
  本次 Beta 的真实副本与 VM 结果见 [审计](docs/app-audits/com-t3tools-t3code.md)。

- **Screen Studio** `com.timpler.screenstudio`：Electron Stable 和 Native Beta 共用 ID，包内名称分别为 `Screen Studio` 和 `Screen Studio Beta`。两条官网规则分别解析各自的 Apple Silicon DMG。当前 Native 下载要求 macOS 27。见 [审计](docs/app-audits/com-timpler-screenstudio.md)。

### Pattern A\* — 共享 bundle id，但 Mozilla `RemotingName` 可检测

Firefox/Thunderbird 的 beta/esr 与 stable **共用 bundle id**，靠 `Contents/Resources/
application.ini` 的 `RemotingName`（baked per-channel）区分——`ReleaseChannel.detect()`
的最高优先信号。版本号的 `b`/`esr` 后缀在安装版被剥掉，**不能**用来检测。

| channel | bundle id | RemotingName |
|---|---|---|
| Firefox beta | `org.mozilla.firefox`（共享）| `firefox-beta` |
| Firefox esr | `org.mozilla.firefox`（共享）| `firefox-esr` |
| Thunderbird esr | `org.mozilla.thunderbird`（共享）| `thunderbird-esr` |

### Pattern A\* — 共享 bundle id，但 app 自带文件里写着渠道（非 ChannelBinding）

`RemotingName` 的同构做法：渠道烤进 bundle 里一个不用启动就能读的文件，
`AppScanner` 在扫描时读出来。与 Pattern B/C 的区别是**这不是用户偏好，是构建产物**。

| App | 磁盘 bundle id | 登记 id | 读的文件 → 信号 |
|---|---|---|---|
| [**我来 wolai**](docs/app-audits/com-wolai-app.md) | `com.wolai.app` | 同左 | 正式版默认 `latest-mac.yml`，历史 Beta 的 `app-update.yml` 声明 `channel: beta`。短版本后缀 `-beta.2` 标识该测试版。 |
| **微信开发者工具** | 2.02 `com.github.Electron`（Electron 出厂默认，三渠道相同）/ 2.01 `com.tencent.webplusdevtools` | `com.tencent.wechatdevtools` | `Resources/app.asar.unpacked/package.json`（2.01 是 `package.nw/`）→ `versionType` 0/1/2 = stable/rc/nightly |
| **Blender**（2026-09-25 接 alpha/beta/rc） | `org.blenderfoundation.blender`（四种构建相同，版本串不带周期） | 同左 | `Contents/MacOS/Blender` 主程序 → `blender_version_init()` 格式串前紧挨的周期字面量对（`" Alpha"/" a"`、`" Beta"/" b"`、`" Release Candidate"/" RC"`，正式版没有）+ `buildinfo.c` 的 commit/分支/UTC 构建时间。`BlenderBuildInfo` |

Info.plist 在 2.02 上**完全不可用**（版本是 Electron 的 `36.6.0`），所以这个 app 的
版本号也一起从 `package.json` 取。三渠道共用一个 `config.json` 端点，各自锚 `"id"`。

### Pattern B/C — 共享 bundle id + app 内开关写的本地信号（ChannelBinding）

这一组包含 7 个 "app 内切换渠道" 的绑定。每个读一个具体偏好/凭证：

| App | bundle id（共享）| 读的信号 | 门控方式 |
|---|---|---|---|
| **Fork** | `com.DanPristupov.Fork` | `applicationUpdateChannel` | feed-swap（`feed.xml` ↔ `feed-stable.xml`）|
| **Surge** | `com.nssurge.surge-mac` | `IncludeBetaBuilds` | feed-swap（`appcast-signed.xml` ↔ `-beta.xml`）|
| **TablePlus** | `com.tinyapp.TablePlus` | `IsReceiveBetaBuild` | header 注入（`X-Tiny-Beta-Update`）|
| **DuoPaste** | `io.duopaste.daemon` | `sparkleIncludePrereleases` | channel-tag |
| **Kuvo Code** | `run.kuvo.code` | `updates.betas`（未设值按短版本 `-beta`） | channel-tag；独立于 Kuvo Box |
| **OrbStack** | `dev.kdrag0n.MacVirt` | `updates_optinChannel`(=`beta`) | channel-tag |
| **CleanShot X** | `pl.maketheweb.cleanshotx` | `activationKey` | license-keyed legit feed（`legit.maketheweb.io/api/v1/appcast`）|

### Pattern B/C 续 — Tailscale（2026-06-06 接 unstable）

- **Tailscale** `io.tailscale.ipn.macsys` — stable + unstable 两轨都接。unstable 经
  `TailscaleChannel` 读 UserDefaults `UnstableUpdatesEnabled`(Bool)→ `.unstable`(新增
  枚举)，channel 门控路由到 `pkgs.tailscale.com/unstable` probe。`pkgs.tailscale.com/rc`
  **404**（无第三消费轨，已否决）。stable/unstable changelog 共用 tailscale.com/changelog。

### Pattern B/C 续 — CapCut（2026-08-27 接 beta）

- **CapCut** `com.lemon.lvoverseas` — 「Version update」窗口里的 **"Get early access to
  beta features"** 复选框。信号**不在 UserDefaults 也不在沙盒容器里**：CapCut 是沙盒 app
  （域在 `~/Library/Containers/com.lemon.lvoverseas/Data/Library/Preferences/`），但两个
  plist 都没有这个键；Qt 把它写进容器外的 INI —— `~/Movies/CapCut/User Data/Config/
  updateInfo` 的 `[General] joinBeta=true`。同目录 `globalSetting` 的 `enableAutoUpdate`
  是**另一组**单选（自动装 vs 只通知），不是渠道，别读错。
- 装机侧还有一个只读的构建标记：`Contents/Resources/PackageConfig.plist` →
  `Channel Name`（stable 装机实测 `capcutpc_0`，beta 包名里是 `capcutpc_beta`）；
  CapCut 自己把它抄进同目录的 `channel` 文件（`tea_channel=capcutpc_0`），所以不用
  找 bundle 路径也能读到。**只在 `joinBeta` 完全没记录时**才用它兜底 —— binding 是
  authoritative、会顶掉 `ReleaseChannel.detect()`，而 detect() 对 CapCut **不是**空
  操作（beta 版本号带 `-betaN`，step 4 本来就判 `.beta`）；没记录就答 stable 会把一台
  从没开过更新窗口的 beta 机器降级成 stable 并藏掉它的更新。`joinBeta=false`（用户显式
  退出）仍然答 stable。
- 门控方式 = channel-gated VendorProbe（无 feed-swap：CapCut 内嵌 Sparkle 只负责装，
  没有 `SUFeedURL`，更新决策来自 ByteDance Settings SDK 的 `update_reminder.*`）。
  两轨同一个匿名端点：`editor-api.capcutapi.com/service/settings/v3/`
  （`aid=359289&device_platform=mac&channel=capcutpc_0&version_code=9.99`，四个参数缺一
  就没有 `update_reminder`）。stable 读 `lastest_stable_url`、beta 读 `lastest_url`，
  版本从包名的 `CapCut_9_3_0_4490_capcutpc_0_…` 里按段抽再用 `.` 拼。
- 三个坑记在 `Recipes/com-lemon-lvoverseas.swift` 的注释里：`update_url` 是**按设备灰度**的选择
  （本机缓存里是 stable、匿名请求里是 beta，两轨都不能读它）；`lastest_sync_url` 是同一
  对象里**第三个** `capcutpc_beta` 包且 build 更旧；`version_code` 会选灰度桶（实测
  `1.0.0` 落到旧桶、`10.0.0` 直接没有 `update_reminder`）。
- **两轨版本字段是反的**（挂载真包量的）：stable 的 short=version=`9.3.0`；beta 的
  short=`9.3.4531`（没有任何 channel 词）、version=`9.4.0-beta4`。两个后果：
  (a) `detect()` 拿的是 short，对 beta 装机**判不出 beta**，所以 `CapCutChannel` 是唯一信号；
  (b) beta 配方必须 `versionIsBuild: true`，否则 `9.4.0-beta4` 比 `9.3.4531` 永远更新，
  正在跑 beta4 的人会被无限劝装 beta4。
- **两轨一键都已接**：`kind: .dmg`，`hostRequirement` = arm64（实测 `lipo` 只有 arm64，
  厂商只发一份产物），Team `22MMUN2RN5` + notarized（两个真实 dmg 都核过，beta 轨还跑过
  一次生产 `vendorDownloadPassesSignatureGate`：真下载 1.24 GB、真解包、真过闸），
  dmg 里只有 `CapCut.app` + `/Applications` 软链，无 pkg / 无 launch item（brew cask
  的 `{"app": ["CapCut.app"]}` + 只 `quit` 的 uninstall 是第二证人）。厂商只给 MD5，
  `checksumPattern` 吃 base64 SHA-512，故未武装 checksum，Team 闸兜底。每次 ~1.24 GB。
- `ChannelProofRegistry` 已登记 beta：`.artifact(#"_capcutpc_beta_"#)` —— token 是从
  beta dmg 自己的 `PackageConfig.plist` 读的，不是照文件名习惯推的。
- 同 bundle id 还有一份 **MAS 副本（adamId 1500855883，版本 19.2.0）**，版本方案完全不同；
  两边不串全靠 `_MASReceipt`（`VendorProbeSource` 拒 MAS、`MacAppStoreSource` 拒非 MAS）。

### Pattern B/C 续 — super.engineering（2026-09-11 接，nightly 是唯一轨）

- **super.engineering** `com.zarifpour.superconductor` — 设置页 "Update channel" 选择器，选择写在
  `~/.super.engineering/settings.json`（改名前是 `~/.superconductor/settings.json`，作为回退）顶层 `update_channel`（实测 `"nightly"`）。厂商 2026-04-05 关了
  stable（它 changelog 里的 #711），现在只有 nightly。`SuperconductorChannel`：`nightly` / 无记录 →
  `.nightly`，其他值 → 无配方的渠道（绝不推 nightly）。门控 = channel-gated VendorProbe（`latest.json`，
  pattern 全部锚在 `"nightly"` 对象里），一键 dmg，`ChannelProofRegistry` 登记
  `.artifact(/nightly/(super.engineering|Superconductor)-nightly-<sha8>-arm64<后缀>.dmg)`（2026-09-23 b4ff1a8d 起文件名前缀改成 `super.engineering-`）。版本是 commit hash，排序靠
  `BuildLineage`（`changelog.json`）。stable 重开时的待办见审计文档。

### Pattern B/C 续 — Athas（2026-11-23 接 stable/beta）

- **Athas** `com.code.athas` — Tauri 0.16.2 起和 GPUI 共用官方 JSON 更新 API，`X-Athas-Update-Channel` 选择渠道。两代分别读取各自的 `settings.json`，GPUI 在没有新配置时沿用 Tauri 的设置。官方 Stable Cask 的副本在用户选 Beta 后查询厂商源；Duo Updater 内显式选择 Homebrew Only 的副本继续走 Cask。旧 `com.code.athas.preview` 的独立更新源返回 204。详见 [审计](docs/app-audits/com-code-athas.md)。

### Pattern B/C 续 — Open Screen Sharing（2026-10-17 接 nightly）

- **Open Screen Sharing** `io.nekohasekai.screensharing` — 设置 → App → Update Track（stable / nightly），选择写在 app
  group 容器 `~/Library/Group Containers/P8XK3KHB48.io.nekohasekai.screensharing/Screen Sharing.sqlite`（GRDB），
  表 `preferences` 的 `updateTrack` 行，`data` 是 JSON（真 app 拨到 Nightly 实测 `"nightly"`）。读这个容器要完全磁盘访问
  （无授权探针实测 EPERM），所以 `OpenScreenSharingChannel` 和 CotEditor 一样走 `FullDiskAccessNeeds` 闸
  （`.openScreenSharingChannel`）；`nightly` → `.nightly`，其他 → nil。门控 = channel-gated VendorProbe
  （`releases/download/nightly/metadata.json` 的 `build`，`versionIsBuild`），一键 pkg，`ChannelProofRegistry` 登记
  `.artifact(/releases/download/nightly/OpenScreenSharing.pkg)`。没有 FDA 时 nightly 副本按 stable 读，不会被降级。

### DBX — Stable 与 Beta（2026-12-27）

从应用设置读取所选渠道。正式版可能直接晋升某个每日包，用完整构建识别同版号的新旧副本。不可读的设置不触发跨渠道更新。[审计](docs/app-audits/com-dbx-app.md)

### Recordly 与 Wox — Stable 与 Beta（2026-12-05）

- **Recordly** 从 `experimentalUpdatesEnabled` 读取实验轨 opt-in。正式和实验轨从官方 GitHub Releases 选择 ARM64 DMG，实验轨可晋升到更新的正式包。 [审计](docs/app-audits/dev-recordly-app.md)
- **Wox** 从厂商设置数据库读取更新轨道。正式和 Beta 使用各自的公开 manifest，Beta 可指向晋升后的正式包。包内数据目录禁止直接换包。 [审计](docs/app-audits/com-github-wox.md)

### Sill — Stable 与滚动 Nightly（2026-12-04）

- **Sill**：两轨共用 `me.saffer.sill.mac`。新版 nightly 读包内 `SillChannel`，再从固定 tag 的签名 manifest 检查 build 和 ZIP。Stable 走 GitHub 版本标签或厂商 Homebrew tap。早期未标记且不匹配已知 stable 构建的副本暂缓检查。应用内的 nightly 开关由厂商专属 Keychain 保存。 [审计](docs/app-audits/me-saffer-sill-mac.md)

### Tower — Stable 与 Beta（2026-12-05）

- **Tower** `com.fournova.Tower3` 的官网包以 `SUFeedURL=NULL` 委托应用选择轨道。读 `GTUserDefaultsUpdatesReleaseChannel`，为 `stable` 和 `beta` 分别选择公开 appcast 和结构化日志。Alpha 与 Development 的访问 token 轨道留给厂商更新器。独立授权产品 Tower 2 的两轨停在 2019 年的 build 362。 [审计](docs/app-audits/com-fournova-Tower3.md)

### Pattern C 续 — RuntimeViewer（2026-10-18 接 beta）

- **RuntimeViewer** `com.JH.RuntimeViewer` — 设置 → Updates →「Include pre-release versions (Beta)」写
  `~/Library/Application Support/RuntimeViewer/settings.json` 的 `update.includePrereleases`（真 app 拨开关实测：开 `true`、关 `false`，文件保留；
  从未改过设置时没有这个文件）。一个 feed，预发布 item 打 `<sparkle:channel>beta`。beta 包的版本号不带后缀
  （3.0.0-beta.7 读 `3.0.0`），`detect()` 没有信号，所以 `RuntimeViewerChannel`：`true` → `.beta`，其他 → `.stable`（权威，和 app 自己一样）。
  标签是派生的，不需要 proof。详见 [审计](docs/app-audits/com-JH-RuntimeViewer.md)

### Pattern C 续 — AirBuild（2026-10-19 接 beta）

- **AirBuild** `plus.yellow.AirBuild` — 设置 → General →「Receive Beta Updates」写 CFPrefs `ReceiveBetaVersions`（真 app 拨开关实测：开 `1`、关布尔 `0`，键保留；从未拨过时没有键）。
  一个 feed，beta item 打 `<sparkle:channel>beta`。beta 包的版本号与 `AirBuildReleaseLabel` 都不带渠道（1.1.120 beta 与 1.1.121 stable 同为 `1.1` / `v1.1-beta.143`），
  `AirBuildChannel`：`true` → `.beta`，其他 → `.stable`（权威）。标签是派生的，不需要 proof。详见 [审计](docs/app-audits/plus-yellow-AirBuild.md)

### Pattern C 续 — TextMate、Maestro（2026-11-11 接 beta / RC，GitHub 规则）

- **TextMate** `com.macromates.TextMate` — Settings → Software Update 写 CFPrefs `SoftwareUpdateChannel`（真 app 拨开关实测：选 beta 写 `beta`，
  改回 release **删掉键**）。prerelease 与正式版 tag 同形、资产同名、包内版本纯数字，`detect()` 没有信号，所以 `TextMateChannel`：`beta` → `.beta`，
  其他 → `.stable`（权威）。beta rule `usePrereleases`，取最新的一个（与厂商 `/releases/beta` 一致）；今天两轨都答 2.0.23。
  详见 [审计](docs/app-audits/com-macromates-TextMate.md)
- **Maestro** `com.maestro.app` — Settings →「Include beta and release candidate updates」写 `~/Library/Application Support/maestro/maestro-settings.json`
  的 `enableBetaUpdates`（真 app 拨开关实测：开 `true`、关 `false`，键保留；`maestro-bootstrap.json` 的 `customSyncPath` 可挪走设置文件）。
  RC 包 `1.1.0-RC` 被 `detect()` 读成 stable，`MaestroChannel`：`true` → `.beta`，其他 → `.stable`（权威）。beta rule 收 `-RC`/`-rc` tag，
  取版本号最高的那一个（app 自己也按版本排序后取第一个）；RC 副本走单独的 beta changelog recipe。详见 [审计](docs/app-audits/com-maestro-app.md)

### Pattern C 续 — CodeEdit（2026-09-12 接，`dev` 是唯一轨的标签）

- **CodeEdit** `app.codeedit.CodeEdit` — Info.plist 自带 `SUFeedURL`
  （`releases/latest/download/appcast.xml`），通用 `SparkleAppcastSource` 覆盖。每个 release 的
  appcast **只有一条 item**，且都打 `<sparkle:channel>dev</sparkle:channel>`（厂商 CI 写死
  `SPARKLE_CHANNEL: dev`；app 的 `allowedChannels` 无条件返回 `["dev"]`；GitHub release 均非
  prerelease）——`dev` 是唯一那条轨的标签，不是预发布轨。没有 binding 时，落后一版的副本不在
  feed 里，推断回退到默认 channel，匹配零条 → unknown。`CodeEditChannel` 是常量 binding：
  `.stable` + `sparkleChannelNames: ["dev"]`，不进 `boundBundleIDs`（没有偏好可监听）。
  **重开条件**：厂商源码里被注释掉的 `if includePrereleaseVersions { return ["dev"] } return []`
  一旦启用，stable 会变成无标签、`dev` 变成 opt-in，届时 binding 必须改读
  `includePrereleaseVersions`，否则会把 `dev` 推给 stable 用户。见
  [审计](docs/app-audits/app-codeedit-CodeEdit.md)。
- **Osaurus** `com.dinoki.osaurus`（2026-09-29 接）— Info.plist 自带 `SUFeedURL`，通用
  `SparkleAppcastSource` 覆盖。feed 160 条 item **全部**打 `<sparkle:channel>release</sparkle:channel>`，
  没有无 tag 的；0.15.12 及更早的 release 不在 feed 里，没有 binding 时这些副本匹配零条 → unknown。
  `OsaurusChannel` 是常量 binding：`.stable` + `sparkleChannelNames: ["release"]`，不进
  `boundBundleIDs`。厂商另有 beta 机制（`-beta` tag → `SPARKLE_CHANNEL=beta`；app 偏好
  `betaUpdatesEnabled` 放行 `release`+`beta`），但至今没发过任何 beta，**beta 未接**：手写 channel 名的
  非 stable binding 需要 `bindingProofs` `.recipeAnchor`，没有真实构建可锚。
  **重开条件**：第一个 `-beta` tag 或第一条 `<sparkle:channel>beta</sparkle:channel>` item 出现 →
  binding 改读 `betaUpdatesEnabled`、加 beta resolution，并以那个真实构建为锚登记 binding proof。见
  [审计](docs/app-audits/com-dinoki-osaurus.md)。
- **SwiftVM** `com.swiftvm.app`（2026-10-12 接）— 渠道**在构建时定死**，app 里没有开关：beta 构建
  （`X.Y.Z-beta.N`）的 `SUFeedURL` 是 `beta-channel` release 上的 `appcast-beta.xml`（item 全打
  `beta`），stable 构建读 `releases/latest/download/appcast.xml`（item 无 tag）；app 的
  `allowedChannels` 看自己版本串里有没有 `-beta.`。没有 binding 时两轨今天也都对，但 beta 副本
  只能靠「自己的 build 还在 beta feed 里」被认成 beta，厂商 workflow 拿不到旧 feed 时会从零重建。
  `SwiftVMChannel` 读 bundle 自己的 `SUFeedURL`：beta feed → `.beta`（tag 由 `.beta` 推导），其余
  nil；不进 `boundBundleIDs`。beta 副本永远留在 beta 轨（每个 stable 都是某个 beta 原样重建、
  build 号相同），与 app 自己的行为一致，不算缺口。见
  [审计](docs/app-audits/com-swiftvm-app.md)。

### 版本后缀分流 续 — Yaak（2026-09-06 接）

共享 `app.yaak.desktop`，两轨都是 GitHub。beta 包的 `CFBundleShortVersionString` 原样
带 `-beta.N`，`ReleaseChannel.detect` 第 4 步判成 `.beta`，两条 rule 各自用 `$` 锚死
tag 与资产名，互不相收。与 WhatCable 的区别是 **Yaak 的 beta rule 不收 stable tag**：
它的 channel proof 锚在下载路径的 `-beta.N` 上，所以不存在「毕业版」那条路，跑 beta 的
副本一直留在 beta 轨。见 [审计](docs/app-audits/app-yaak-desktop.md)。

### Pattern A 续 — VS Code Insiders（2026-06-06 接）

- **VS Code Insiders** `com.microsoft.VSCodeInsiders`（显示名 "Code - Insiders" → detect
  读独立词 "Insiders" → `.preview`）。probe 走 `update.code.visualstudio.com/.../insider/
  latest`，**版本必须连 `-insider` 后缀一起抽**(`1.124.0-insider`，否则永远幽灵更新)；
  `name` 仅月度 minor 跳号(每日构建只换 commit hash，Info.plist 不暴露)→ 月度粒度，
  Insiders 本就每日自更新。一键 = zip 就地换(同 stable)。本机已装、harness ✓。

### Android Studio Preview — Canary + Beta（2026-06-06 接，§2 旧条已落地）

- **Android Studio** Canary/Beta 与 Stable **全部共享** `com.google.android.studio`、
  CFBundleName 全是 "Android Studio"、marketing 版截断成 "2026.1"——唯一 channel 信号是
  **bundle 文件名**(brew-cask 重命名 "… Preview Canary/Beta"，Stable 留 "Android Studio")。
  `ReleaseChannel.detect` step 0.5 对该 id 专属读文件名(canary>beta>preview 优先，绕开
  channelWord 把 preview 排在 beta 前的坑)；裸 dmg "Android Studio Preview.app" → `.preview`
  → 无配方 → 安全跳过(不会被误推 stable)。两条 VendorProbe 走官方 releases-list JSON
  (`jb.gg/android-studio-releases-list.json`)，**比 `build` 字段**(`AI-261.…`，与装机
  CFBundleVersion 逐字符相同；marketing 截断无法比)`versionIsBuild:true`；Beta 轨当前发 RC，
  故接受 channel `Beta|RC`、文件名 `beta|rc`。修了原 §284 错注释(曾称 Canary 被跳过，实为
  误判 .stable 的潜在跨轨覆盖 bug)。两轨本机已装、harness ✓。

---

## §2 TODO — Pattern A 未覆盖（可做，独立 bundle id）

> 候选已于 **2026-06-04 用 `brew info --cask` 实测复核**（时效性：cask 名/版本会变）。

- [x] **VS Code — Insiders** ✓（2026-06-06 接，见 §1）。bundle id 实测为
      `com.microsoft.VSCodeInsiders`（如预期）；版本带 `-insider` 后缀是关键陷阱。
- [x] **Android Studio — Canary + Beta** ✓（2026-06-06 接，见 §1）。实测 bundle id 是
      **共享的 `com.google.android.studio`**（非旧记的 `-EAP`），改用 bundle 文件名检测 +
      releases-list JSON 的 `build` 字段比对。
- [ ] ~~**Edge — Canary**~~ · `com.microsoft.edgemac.Canary` —— **受阻**：
      `edgeupdates.microsoft.com/api/products?view=enterprise` 只列 Stable/Beta/Dev，
      不含 Canary（Canary 走 EdgeUpdate/Omaha，无公开企业 JSON）。暂搁。

- [x] **Jan — nightly** · `jan-nightly.ai.app`（Pattern A），VendorProbe 读公开 feed `delta.jan.ai/nightly/latest.json`（`.nightly`，每个架构一条），一键 `.app.tar.gz`，ChannelProof `.artifact("/nightly/Jan-nightly_")`。详见 [审计](docs/app-audits/jan-ai-app.md)（2026-10-08 接入）

### 2026-06-06 渠道扫描新增 — Pattern A

- [x] **Brave Browser — Beta** · `com.brave.Browser.beta`（独立 app：`Brave Browser Beta.app`）
      Sparkle feed `updates.bravesoftware.com/sparkle/Brave-Browser/beta/appcast.xml`，
      版本号 `1.92.x`，已验证 brew cask `brave-browser@beta` 存在。
      VendorProbe 已接入（`channel: .beta`，`sparkle:shortVersionString` attribute 提取 4-part 版本）。
- [x] **Brave Browser — Nightly** · `com.brave.Browser.nightly`（独立 app：`Brave Browser Nightly.app`）
      Sparkle feed `updates.bravesoftware.com/sparkle/Brave-Browser/nightly/appcast.xml`，
      版本号 `1.93.x`，已验证 brew cask `brave-browser@nightly` 存在。
      VendorProbe 已接入（`channel: .nightly`，同 Beta 模式）。
- [x] **Vivaldi — Snapshot** · `com.vivaldi.Vivaldi.snapshot`（独立 app：`Vivaldi Snapshot.app`）
      Sparkle feed `update.vivaldi.com/update/1.0/snapshot/mac/appcast.xml`，
      已验证 brew cask `vivaldi@snapshot` 存在。
      VendorProbe 已接入（`channel: .preview`，`ReleaseChannel` 新增 `snapshot` → `.preview` 映射）。
      测试通过。

---

## §2b TODO — Pattern B/C 候选（app 内切换，需真机验证信号）

> 以下 app 有明确 in-app channel toggle，但切换后是否留下可读的本地信号（defaults/plist）
> 仍需真机 diff 确认。不要直接标为 detectable。

- [x] **IINA** · `com.colliderli.iina` — Preferences → General → **"Receive beta updates"**
      checkbox。源码确认 UserDefaults key 为 `receiveBetaUpdate`（Bool，默认 false）。
      真机验证：切换后 `defaults read com.colliderli.iina receiveBetaUpdate` 返回 `1`。
      已接入 `IINAChannel`（feed-swap：stable `appcast.xml` ↔ beta `appcast-beta.xml`），
      注册到 `ChannelBinding`，测试通过。

- [x] **VimR** · `com.qvacua.VimR` — Preferences → Advanced → snapshot updates。源码确认
      整个 app 状态是 UserDefaults key `"168"` 下的一个字典，开关是其中的
      `use-snapshot-update-channel`（Bool，默认 false）。bundle 不声明 `SUFeedURL`，
      `VimRChannel` 两轨都给 feed（stable `appcast.xml` ↔ snapshot `appcast_snapshot.xml`，
      snapshot = `.preview`）。snapshot 解析用临时写入的偏好验证（见
      `docs/app-audits/com-qvacua-VimR.md`）；没有在真 app 里拨开关。

- [x] **Carbon Copy Cloner** · `com.bombich.ccc` — Settings → Software Update →
      **"Inform me of beta releases"** checkbox。**已接入（2026-08-29，见
      `docs/app-audits/com-bombich-ccc.md`）**——此前记为"阻塞，需人工抓包"，实际
      不需要：`download_ccc.php?v=latestbeta`（**无连字符**，之前只试过 `?v=beta` 和
      `?v=latest-beta`）就直接 302 到真实 beta 构件
      （`ccc-7.1.7-b7.8389.zip`），跟 stable 同构。真机验证过下载并展开的真实 zip
      （`CFBundleShortVersionString="7.1.7-b7"`，Team `L4F2DED5Q7`，与 stable 一致，
      已公证）。channel 信号是版本串的短 `-b<N>` 后缀，`ReleaseChannel.detect()` 新增
      按 bundle id 限定的 step 0.8。两 channel 均仅检测，未接一键（装机带特权
      helper/LaunchDaemon/XPC，一键是独立范围决策）。

- [ ] **MusicBrainz Picard** · `org.musicbrainz.Picard` — Options → General → Startup 的（master 源码 `picard/ui/options/startup.py`）
      「Update types to check」（`update_level` 0 stable / 1 beta / 2 dev，`in_profile=True`）。beta 构建同
      bundle id，版本串带 `rc`/`b`（`3.0.0rc4`），`ReleaseChannel.detect()` 判成 stable，走 stable rule。
      当前 beta（3.0.0rc4）落后于 stable 3.0.2，没有漏掉的构建；下一个 beta 周期前决定接法
      （`installedTagPrefix` rule 或读 INI 偏好，INI 位置未在真 app 上确认）。见
      `docs/app-audits/org-musicbrainz-Picard.md`。

- [ ] **WhatCable** · `uk.whatcable.whatcable` — Settings → **"Receive beta updates"**
      checkbox。**版本检测这一半已经不需要它**：beta 包的
      `CFBundleShortVersionString` 原样带 `-beta.8`（实测 v1.5.0-beta.8 的
      Info.plist），`ReleaseChannel.detect()` 第 4 步就判成 `.beta`，两条 GitHub rule
      已于 2026-09-06 接入（见 `docs/app-audits/uk-whatcable-whatcable.md`）。
      **剩下的缺口是一格，但有两条路走进去**：(1) 跑 **stable** 构建却把开关打开的用户，
      厂商自己的更新器会给他 beta，我们只给 stable；(2) 更要紧的是，跑 beta 的副本一旦接受
      我们提供的「毕业版」stable，`detect` 就判它 `.stable`，从此由 stable rule 服务——
      **是 DuoUpdater 自己把他送进第 (1) 格的**。（厂商的更新器会把他带回去，所以不是死路，
      但那是靠别人的软件兜底。）UserDefaults key 是 `receiveBetaUpdates`
      （app 源码 `Sources/WhatCable/App/AppSettings.swift`，注释自陈关掉时
      "keeps hitting releases/latest, which GitHub never returns a pre-release from"）
      —— **未做真机 diff 确认落盘行为**，按本节规矩不得直接当作 detectable。
      补法是一个 `ChannelBinding`，形状同 `IINAChannel`。

- [x] **CotEditor** · `com.coteditor.CotEditor` — Settings → **"Update to prereleases when available"**
      （`checksUpdatesForBeta`，官方条件是 `Bundle.main.version.isPrerelease || checksUpdatesForBeta`，
      feed 标签 `prerelease`）。**2026-09-06 接过一版又撤了**，撤的原因不是这个开关：
      feed 只保留最新一条 beta，旧 beta 副本在 feed 里找不到自己的 build，`allowedChannels`
      退回默认渠道，而 `bestItem` 按 build 跨轨排序、`evaluate` 两边都有 build 时只比 build
      —— 于是 `7.1.0-beta.3`（840）被推 `7.0.9`（843），**marketing 上是降级**，且没有任何
      一道闸拦得住（仓库里只有架构降级守卫）。所以这一格**先欠着的不是 binding，是一条
      「远端 marketing 比装机的旧就不提供」的守卫**，那条落在每个 Sparkle app 的检查路径上，
      要单独走一轮复审。实测与链条见 [审计](docs/app-audits/com-coteditor-CotEditor.md)。
      **2026-09-06 已接入，但不是走 appcast。** 先补了降级守卫（#368），再换源：
      两条 GitHub 规则（历史完整、tag 自己说明在哪条轨）+ `CotEditorChannel` 读
      `checksUpdatesForBeta`（在沙盒容器里）。厂商的判据是
      `Bundle.main.version.isPrerelease || checksUpdatesForBeta`，所以 binding 只答
      「框勾了」这一半，没勾时返回 **nil** 让 `detect()` 读版本串——返回 `.stable` 会
      关掉 `detect()`，把没勾过框的 beta 副本钉在 stable 轨上。四种状态打真实端点验过。
      `sparkleChannelName(.beta)` 与 feed 的 `prerelease` 对不上这件事随着换源一起消失了。

- [x] **Docker Desktop — Nightly** · `com.docker.docker` — 当前用户 Docker 设置中的
      `UseNightlyBuildUpdates=true` 选择 `desktop-stage.docker.com/mac/main/arm64/appcast.json`，
      Stable 与 Nightly 各有检测和全量 DMG 安装规则。`AcceptCanaryUpdates` 影响同一渠道内的分批推送。
      实测见 [审计](docs/app-audits/com-docker-docker.md#历史与实测)。

- [ ] **OpenClaw** · `ai.openclaw.mac` — 渠道来自 Gateway `update.channel`（运行中 Gateway 优先，兜底 `~/.openclaw/openclaw.json`）：beta/dev → 标签 `beta`；extended-stable → 只认该标签。2026-10-08 appcast 近 100 版 0 条带标签；出现带标签条目即接 ChannelBinding（否则 extended-stable 会被 duo 跨轨推）。详见 [审计](docs/app-audits/ai-openclaw-mac.md)
- [ ] **Superwhisper** · `com.superduper.superwhisper` — 二进制有 `includeBetaUpdates` 键、无 UI 文案；feed 233 条 0 标签，猜的 4 个 beta feed 都 404。需真 app 确认键与机制（agent 类 app）后再定 binding。详见 [审计](docs/app-audits/com-superduper-superwhisper.md)
- [ ] **AstrLink — preview** · `com.astrlink.desktop` — app 内 `UpdateChannel { Stable, Preview }`，存于 Tauri `app_config_dir` 的 `desktop-preferences.json` → `updates.channel`（源码 `apps/desktop/src-tauri/src/updates.rs` / `preferences.rs`）；preview 读 `/releases` 取 SemVer 最高（含 pre-release）。2026-10-13 共 17 个 release、0 个 pre-release，所以 preview 与 stable 现在给同一版。第一个 pre-release 出来后：真包读版本串、真 app 确认落盘，再接 `ChannelBinding` + `usePrereleases` 规则。详见 [审计](docs/app-audits/com-astrlink-desktop.md)
- [ ] **Loop — Development** · `com.MrKai77.Loop` — 一个滚动 prerelease（tag 恒为 `prerelease`），版本只在 release 名字 `🧪 1.4.3 (1783)` 里，同营销版本下按 `CFBundleVersion` 比；app 内开关 CFPrefs `includeDevelopmentVersions`（默认值不写盘）。dev 副本已由 `detect()` 0.995 判为 `.dev`、不再被推 stable；接轨需要 `GitHubReleasesSource` 能从名字读版本并按 build 比。详见 [审计](docs/app-audits/com-MrKai77-Loop.md)
- [ ] **Snipaste — beta** · `com.Snipaste` — 设置里有「Include beta builds」（`cb_betaUpdate`），偏好键与 app 的 feed 地址都不是二进制里的字面量（feed 运行时拼 `https://%1`）。stable 读官网 `versions` JSON，只有 stable。changelog 最近一个不限平台的 beta 是 `v2.8.3 Beta2`（2022-12-25），之后只有 Linux beta。需真 app 拨开关读 `~/.snipaste/config.ini` 并抓包，再定 binding。详见 [审计](docs/app-audits/com-Snipaste.md)
- [x] **OpenChamber — v2-preview** · 同 `dev.openchamber.desktop`，版本 `2.0.0-preview.N` → `detect()` 判 preview；`.preview` GitHub rule 只读 stable，preview 拷贝被推 stable（与 app 自己的更新器一致，用户 2026-10-08 定）。详见 [审计](docs/app-audits/dev-openchamber-desktop.md)

---

- [x] **AdGuard** · `com.adguard.mac.adguard` — 正式版、Beta、Nightly 共用 Bundle ID。真包的 `AGChannel` 标注轨道，各自声明提供签名下载的 appcast。当前与旧 feed、对应版本历史见 [AdGuard 审计](docs/app-audits/com-adguard-mac-adguard.md)。应用内切轨的偏好行为待实测。

## §2c 扫描 2026-08-27（CapCut 落地后复扫）

**方法**（复现用，别凭记忆重列一遍）：

1. 已覆盖集从**代码**再生成，不信本账本 —— 配对 `Recipes/*.swift` 里 `probes:` /
   `githubRules:` 段内每个初始化器的 `bundleID:`→`channel:`，加 `*Channel.swift` 的
   `bundleID`。2026-08-27 当时的结果：VendorProbe 116 个 id / 32 个带非 stable channel；
   GitHub 67 / 4；ChannelBinding 12 个 app。（那时读的是 `VendorProbeRecipe.swift` /
   `GitHubReleasesSource.swift` 里的字面量表；2026-09-14 recipe 按家族拆进
   `DuoUpdaterCore/Sources/DuoUpdaterCore/Recipes/` 之后，照旧读那两个文件会**静默得到空集**。）
   在仓库根目录跑：

   ```sh
   python3 - <<'EOF'
   import glob, re
   seen = {"probes": {}, "githubRules": {}}
   for path in sorted(glob.glob("DuoUpdaterCore/Sources/DuoUpdaterCore/Recipes/*.swift")):
       text = "".join(l for l in open(path) if not l.lstrip().startswith("//"))
       for kind in seen:
           m = re.search(r"^        " + kind + r": \[\n(.*?)^        \]", text, re.M | re.S)
           if not m:
               continue
           for init in re.split(r"(?=^        [A-Za-z.]+\()", m.group(1), flags=re.M):
               ids = re.findall(r'bundleID:\s*"([^"]+)"', init)
               if len(ids) != 1:
                   continue
               ch = re.search(r"channel:\s*\.(\w+)", init)
               seen[kind].setdefault(ids[0], set()).add(ch.group(1) if ch else "stable")
   for kind, d in seen.items():
       print(kind, len(d), "ids /", sum(1 for s in d.values() if s - {"stable"}), "with a non-stable channel")
   EOF
   ```

   2026-09-14 跑出 `probes 133 ids / 33`、`githubRules 85 ids / 9`。它看不见 bundle id
   来自常量或 helper 的条目（Alfred 的 `AlfredChannel.bundleID`、OrbStack 的
   `orbStackRecipe`、CapCut 的 `capCutRecipe`、Windscribe 的两条轨道），同一天编译后的
   registry 是 probes 136 / 37、githubRules 85 / 9 —— 差的正是这几条。
2. 本机 138 个 app 逐个读 `Info.plist` 取 bundle id，减去已覆盖 → 121 个候选池。
3. Homebrew **全量** cask API（7712 条）里找 `@beta|@nightly|@dev|@canary|@preview|
   @insiders|@alpha|@rc|@snapshot` 变体（129 个 base），与本机安装交集 → 16 个。
4. **本机 preferences 全扫**（`~/Library/Preferences` + 沙盒容器 + Application Support，
   顶层键与嵌套键两遍）找已经写下渠道信号的域。

### 最重要的是一条阴性结论

**第 4 步在未覆盖的 app 里一个新的 B/C 信号都没扫到。** 命中的只有已覆盖的
`com.netease.uuremote`（`channel=gwqd`）和自家 `ClaudeUsageMenuBar`（见下）。
其余全是误报（`previewCorner`、`ImagePreviewTranslate*`、`KeyboardShortcuts_togglePreview`
这类 UI 键）。

意思是：**这台机器上「app 内拨开关 + 已留下可读信号」这口井基本打干了**。剩下的缺口不是
「还没找」，是「必须先装一份 beta 包才能回答」。

### ClaudeUsageMenuBar —— 查了，不是缺口

`com.jizhi0v0.claude-usage.menubar`，prefs 里有 `sparkleIncludePrereleases=true`
（DuoPaste 同款键），appcast 20 条 item **全部**带 `<sparkle:channel>beta</sparkle:channel>`、
零条无标签，装机版本 `0.3.384-beta.1440+fd58749`。

一度以为是缺口（`ReleaseChannel.detect()` 对 `-beta.NNNN+sha` 这种形状故意不判 beta，
所以会读成 stable）。**实测推翻**：`duo check --json` 显示 `source: Sparkle` /
`status: up-to-date` / latest == installed —— `SparkleAppcastSource` 会从**装机构建反推**
`<sparkle:channel>`，beta 条目没被滤掉。**不需要 ChannelBinding，勿重开。**

### Pattern A 未覆盖 —— 两个（`termius@beta` 已接，见 §1；VSCodium Insiders 已接，
见 issue #92、`docs/app-audits/com-vscodium-VSCodiumInsiders.md`）

| cask 变体 | 装出来的 app | 本机 stable |
|---|---|---|
| `postman@canary` | `PostmanCanary.app` | Postman 12.25.6 |
| `db-browser-for-sqlite@nightly` | `DB Browser for SQLite Nightly.app` | 3.13.1 |

→ 各自 `/app-audit`，但**都得先装一份对应渠道的包**才能拿到 bundle id 和版本方案，
否则只是猜。两个都不急。

### 同 bundle id + `@channel` cask —— 七个（渠道在**下载时**选，不是 app 内切）

`keepassxc`(@beta/@snapshot)、`keka@beta`、`kitty@nightly`、`telegram-desktop@beta`、
`utm@beta`、`vlc@nightly`、`freelens@nightly` —— cask 装出来是**同名 app**。

对检测而言，关键问题不是「有没有开关」，而是**「装上非 stable 包之后，bundle 里有没有
渠道标记」**（CapCut 的 `PackageConfig.plist` → `Channel Name` 就是这种标记，而它的
`CFBundleShortVersionString` 反而**不带**任何 channel 词）。这个问题**只有拿到真包才能
回答**，凭 cask 元数据答不了。

> 注意 `vlc@nightly`：VLC 的 stable 已在 VendorProbe 覆盖（`org.videolan.vlc`），
> nightly 是否同 id 未查。

### 2026-08-27 当天补完：九个非 stable 包全部下载实测

上面那句「只有拿到真包才能回答」当天就做了 —— 九个包全下下来挂载读了 `Info.plist`、
`codesign`、`spctl`，然后删掉。**结论和从 cask 元数据猜的很不一样**，逐条记下来。

| App | 非 stable 包 | bundle id | 本地渠道标记 | 签名 | 判定 |
|---|---|---|---|---|---|
| **Termius Beta** | `com.termius-beta.mac` 9.43.1 | **独立** | `CFBundleName`="Termius Beta" | Team `6KN952WR85` 公证 | **A，可接** |
| **VSCodium Insiders** | `com.vscodium.VSCodiumInsiders` 1.126.04518-insider | **独立** | app 名 + 版本后缀 | Team `VC39D2VNQ7` 公证 | **A，可接** |
| **DB Browser nightly** | 同 id 3.13.99 | 同 | **只有 app 文件名** `DB Browser for SQLite Nightly.app`（`CFBundleName` 仍是 "DB Browser for SQLite"）| Team `88DD6Y8X83` 公证 | **A-ish**，靠文件名，`detect()` 已有自己的 step 0.6（issue #94；不是复用 Android Studio 的 step 0.5）|
| **Freelens nightly** | 同 id `2.0.0-0-nightly-2026-08-26` | 同 | **版本串带 `nightly`** | Team `TFR6NT55MB` 公证 | 可接，但要给 `detect()` 加规则 |
| **VLC nightly** | 同 id `4.0.0-dev` | 同 | 版本串带 `-dev` | **未签名**（`TeamIdentifier=not set`）| 检测可做，**一键不可**（Team 闸必拒）→ 立项 #95，`docs/app-audits/org-videolan-vlc.md` |
| **KeePassXC snapshot** | 同 id `2.8.0-snapshot` | 同 | 版本串带 `-snapshot` | **无可用签名** | 同上；且该 URL 只有 x86_64（已核实无 arm64 替代路径）→ 立项 #95，`docs/app-audits/org-keepassxc-keepassxc.md` |
| **UTM beta** | 同 id 5.0.5 / build 124 | 同 | **本地无**；已安装版本的 exact GitHub release 有权威 `prerelease` 位 | Team `WDNLXAD4W8` 公证 | **已接**：远端判轨 + 线锚定候选 + 一键 + 分轨 changelog |
| **kitty nightly** | 同 id 0.48.2 | 同 | **无，版本与 stable 完全相同** | Team `NTY7FVCEKP` 公证 | **D** |
| **Postman Canary** | — | — | — | — | **死轨**：cask `disabled: true`，版本停在 `11.2.14-canary240621-0734`（2024-06），stable 已 12.25.6 |

**三个 cask 是假线索，别再当候选**：

- `keepassxc@beta` → 指向的就是 **stable 那个包**（2.7.12），退化成 stable 的别名。
  真正的预发轨是 `keepassxc@snapshot`（2.8.0）。
- `keka@beta` → 同样指向 stable 的 `Keka-1.6.7.dmg`。
- `telegram-desktop@beta` → 那是 **`Telegram Desktop.app`（tdesktop 7.1.2）**，和本机装的
  `ru.keepcoder.Telegram` 12.9（TelegramSwift）**是两个客户端**。后者的 `telegram` cask
  没有任何 `@beta` 变体。上一轮把它们配成一对是错的。

**另注**：VS Code Insiders（`com.microsoft.VSCodeInsiders`）**早已覆盖**，别和
VSCodium Insiders 混。两者 cask 分别是 `visual-studio-code@insiders` 和 `vscodium@insiders`。

### 从这九个包里学到的通则

**「同 bundle id」不等于「不可判」，得看标记落在哪一层**，实测出现了四种：

1. **独立 bundle id**（Termius、VSCodium Insiders）—— 最干净，detect 免费。
2. **只有 app 文件名带**（DB Browser）—— `CFBundleName` 不带，所以 `channelWord` 抓不到；
   要走 `detect()` step 0.5 那种按 bundle id 专属读文件名的路子。
3. **版本串带**（Freelens `nightly` / VLC `-dev` / KeePassXC `-snapshot`）—— 现有
   `detect()` step 4 只认 `esr` / `bN` / `aN` / `-betaN`，这三种**一个都不匹配**，
   要加规则才判得出来。
4. **什么都不带**（kitty）—— 真 Pattern D。UTM 曾归在这里，但 2026-09-03 找到一个不靠
   版本号猜测的远端证据：用已安装的纯数字版本查 exact GitHub release，再读上游权威
   `prerelease` 位。exact tag 不存在或应答不再带该字段就 fail closed。

   ⚠️ **但 `prerelease` 位只用来判"这份拷贝是什么"，不能用来决定"该给它什么"。** UTM 的
   预览不是平行轨，是每条线的前半段：131 条 release 里 78 条是 prerelease，`v4.7.0…v4.7.3`
   是 Beta 而 `v4.7.4`/`v4.7.5` 转正。把预览装机限制成"只收 prerelease"会在每次转正时静默
   断供 —— 按真实历史复算出现过 **14 次**，最长约 7.5 个月、错过 4 个正式版；而"取全局最新"
   又会把 `v4.7.3` 的用户推到还没转正的 `v5.0.5`。正确的候选是
   `max(装机大版本线的最新 release, 全局最新正式版)`。细节见 `docs/app-audits/com-utmapp-UTM.md`。

还有一条和一键有关：**公证与否和渠道无关，必须逐包验**。同样是 nightly，Freelens/kitty/
DB Browser 是 Developer ID 公证的，VLC 和 KeePassXC **完全没签名** —— 后两者就算接了检测，
`VendorInstaller` 的 Team 闸也必然拒绝，只能是 detection-only。

### 排序建议

1. **Termius Beta** —— 已接（issue #91，2026-08-27，`docs/app-audits/com-termius-dmg-mac.md`）。
   当时这里写「stable 本身也还没覆盖（`com.termius.mac` 不在任何 registry 里）」是
   **错的**：`com.termius.mac` 是 MAS 沙盒购买副本，装机验证 `MacAppStoreSource`
   通用覆盖，不需要 registry；真正的官网 dmg stable 是 `com.termius-dmg.mac`，
   2026-08-16 已经在 `VendorProbeRecipe` 里注册，只是当时没人把两个 bundle id
   对上号。**VSCodium Insiders** —— 独立 id、已公证，已接（issue #92，2026-08-27，
   `docs/app-audits/com-vscodium-VSCodiumInsiders.md`）。
2. **DB Browser nightly** —— 需要文件名检测，有 Android Studio 的现成范式（`detect()`
   已有自己的 step 0.6，见上）。
3. **Freelens / VLC / KeePassXC** —— `detect()` 的版本串规则已加（issue #93 已解决）；
   VLC/KeePassXC 尚未接 recipe，且后两者只能检测不能一键（未签名，见 issue #95）。
4. **UTM** —— 已接（2026-09-03）：exact-release 远端判轨、线锚定候选、stable/beta 一键和分轨 changelog。
   **kitty** 仍归入 §3 死轨，本地无信号，也没有可按已安装版本反查的固定 nightly release。

### Jellyfin Server — rc（2026-10-16 查，未接）

`Jellyfin.Server` 的 rc 包（`repo.jellyfin.org/files/server/macos/preview/v<ver>-rcN/`）与 stable
同 bundle id、同 Team，版本串是 `12.0-rc7`（真包实测）。`detect()` 把它读成 stable，stable recipe
给出终版（`channel-verify`：`UPDATE 12.0-rc7 → 12.2`）。缺口只在 rc 窗口期：装着下一大版本 rc 的副本
不会被推下一个 rc（`13.0-rc1` 对 `12.2` 判为已最新，测试钉住）。没有 `latest-preview` 别名，
rc 目录在终版发布后仍留着，接 preview 轨需要 `detect()` 加一条 bundle 限定的 `-rcN` 规则，外加一条
在 rc 与终版之间取高的 probe。`unstable/` 只发 tar.xz（不是 .app），不算可装的轨。
详见 [审计](docs/app-audits/Jellyfin-Server.md)。

### Headroom — beta（rc）（2026-10-22 查，未接）

`com.extraheadroom.headroom` 的 rc 包与 stable 同 bundle id、同 Team，版本串 `0.9.47-rc.3`（真包实测）。
`detect()` 把它读成 stable，stable rule 判为已最新（不降级）；缺口只在 rc 窗口期看不到新 rc。app 自己在
版本带 `-`、`HEADROOM_BETA_CHANNEL` 为真或 `~/Library/Application Support/Headroom/beta_channel` 存在时
读 `staging-rolling/latest.json`，那里会落后于最新的 rc tag（2026-10-22：rc.3 已发，端点仍是 rc.2）。
接 beta 需要 `detect()` 加一条 bundle 限定的 `-rc.N` 规则、一条读 `staging-rolling/latest.json` 的
VendorProbe，以及读哨兵文件的 `ChannelBinding`。详见 [审计](docs/app-audits/com-extraheadroom-headroom.md)。

---

## §3 死轨 — Pattern D / 不可行（已否决，**勿重开**）

同 stable bundle id 会就地覆盖、或纯应用内/服务端 opt-in 无本地痕迹、或已停产。

- ◐ **Suspicious Package — 历史 4.5.1 Preview** · [官方 4.6 历史](https://www.mothersruin.com/software/SuspiciousPackage/relnotes.html) 说明它随后成为 4.6；2026-11-16 实际请求 `preview.html` 已重定向到 stable `update.html`（4.8），没有独立活动 Preview 轨。旧 Preview 真包未取得，标准 4.5.1 存档 URL 返回 404，未宣称该组的渠道判断或一键已验证；明确 `.preview` 的副本仍由 stable 渠道闸拒绝。取得旧 bundle 后先确认其真实信号和更新目的地，不从历史网页推断包内标记或新增猜测的 feed。见 [审计](docs/app-audits/com-mothersruin-SuspiciousPackageApp.md)。
- ✗ **Sublime Text — Dev** · 同 `com.sublimetext.4`，license 门控，就地替换 stable
- ✗ **Sublime Merge — Dev** · 同 `com.sublimemerge`，同上
- ✗ **Slack — Beta** · 同 `com.tinyspeck.slackmacgap`，应用内 opt-in，无独立下载（beta 有独立 changelog 但无法区分安装）
- ✗ **MS Office（Word/Excel/…）— Insider Slow/Fast** · 与 Production 同 bundle id，MAU 内部 ring 切换，无独立端点
- ✗ **MS Teams — Public Preview** · 应用内开关，非独立构建
- ✗ **Obsidian — Insider** · 付费 Catalyst 早鸟，无独立 macOS 自更新 feed
- ✗ **Dropbox — Beta** · 论坛分发，口径混乱
- ✗ **Bartender — Test Builds** · 同 `com.surteesstudios.Bartender`；7.0.2 / 7.0.3 的测试版说明页在（`…/Bartender7/updates/7-0-2/rnotes.html`），但不在 AppcastB7 里，测试版 feed 地址与 app 内开关都没找到（2026-10-10）。详见 [审计](docs/app-audits/com-surteesstudios-Bartender.md)
- ✗ **Zettlr — Nightly** · 同 `com.zettlr.app`；`nightly.zettlr.com` 每周一从 `develop` 构建，版本恒为 `<stable>+nightly`（2026-10-12 的包 = `4.8.0+nightly`），build 之间没有可排序的东西。`ReleaseChannel.detect` 把它判为 nightly、不推任何东西（以前被推同号正式版）；勾了 beta 的 nightly 副本 `ZettlrChannel` 也不作答，不会被 binding 改判 beta。beta 轨已接（`ZettlrChannel`）。详见 [审计](docs/app-audits/com-zettlr-app.md)
- ✗ **Plex — Beta** · Plex Pass 应用内，非独立下载
- ✗ **Audacity 4 prerelease（alpha/beta）** · `org.audacityteam.Audacity`（与 3.x 只差大小写），版本 `4.0.0` 无后缀；4.x stable 另起 `org.audacityteam.audacity4`；`latest.test.json` 停在 beta 4，暂无可接构建（2026-10-08）
- ✗ **Audacity 3 经旧 `audacity` cask 安装** · Caskroom 里是 `audacity`、`.app` 只对得上 `audacity@3`，Homebrew 不应答；现在落到 3.x GitHub rule，被推 3.7.9（≤3.7.8 一键被 Team 闸拒）（2026-10-08）
- ◐ **Calibre — preview** · 同 `net.kovidgoyal.calibre`，`download.calibre-ebook.com/preview/` 每周构建；`detect()` 按厂商 `setup/publish.py` 写明的「第三段 ≥100」判 preview（2026-10-08）。preview 自己的更新源没接；brew 装的 preview 拷贝由 Homebrew 推下一个 stable。详见 [审计](docs/app-audits/net-kovidgoyal-calibre.md)
- ✗ **Edge — Extended Stable** · 只是更慢的 stable，不单独成轨
- ✗ **MacUpdater** · 2026-01-01 已停更
- ✗ **Zen Browser — Twilight(nightly)** · 同 `app.zen-browser.zen`，twilight 是 prerelease tag，stable rule 已用 `usePrereleases:false` 排除；无检测信号
- ✗ **Ghostty — Tip(nightly)** · 同 `com.mitchellh.ghostty`，tip 滚动 tag 的 dmg 与 stable 同名同 id，无检测信号
- ✗ **JetBrains Toolbox — EAP** · 同 `com.jetbrains.toolbox`，无独立 EAP cask，无检测信号
- ✗ **Cursor — Nightly** · 同 `com.todesktop.230313mzl4w4u92`，无独立 nightly 下载/信号
- ✗ **LM Studio — Beta** · 同 `ai.elementlabs.lmstudio`，版本 API 无 channel 参数
- ✗ **DBeaver — Early Access** · 同 `org.jkiss.dbeaver.core.product`，EA 共享 id、标签格式同 stable
- ✗ **Beekeeper Studio — Beta** · 同 `io.beekeeperstudio.desktop`，同 repo prerelease，stable rule 已排除
- ◐ **Insomnia — Beta 可接（已不是死轨）/ Alpha 仍受阻** · 同 `com.insomnia.app`（共享 id）。真机验证 2026-06-06：beta 构建 `CFBundleShortVersionString` **保留** `13.0.0-beta.0` 后缀（无 Mozilla 式剥离）。**更正 2026-09-14**：原先这里写 `ReleaseChannel.detect()`「不解析版本后缀」、`channel: .beta` rule 永远选不中——自 `87fafac7`（2026-08-30）起 `detect()` 第 4 步严格识别整串以 `-beta.<数字>` 结尾的版本，beta 的检测前提已具备，**只差一条 `channel: .beta` rule**（GitHub prerelease tag + `Insomnia.Core-<ver>-beta.N.dmg` 资产已就绪；见 `docs/app-audits/com-insomnia-app.md`）。`-alpha.N` 仍不被 `detect()` 识别（第 4 步和版本尾词表都没有 alpha），alpha 仍受阻。
- ✗ **Postman — Canary** · 已停产（cask `postman@canary` 2025-11-15 disabled）
- ✗ **RustDesk — Nightly** · 同 `com.carriez.rustdesk`，同 repo prerelease，stable rule 已排除
- ✗ **1Password — Beta** · 同 `com.1password.1password`，cask 装同名同 id；vendor API 仅服务 NIGHTLY 且需 auth
- ✅ **Raycast — v2** · **更正 2026-08-27**：旧判断「Beta(v2) 应用内 opt-in、无独立下载」已经过期。
  v2 于 2026-08-25 转正（GA 2.0.6.0），**不是 channel 问题**：Raycast 现在开着两条 train，
  归属由**机器**而非用户偏好决定 —— v2 要求 macOS Tahoe + Apple Silicon
  （https://www.raycast.com/new），v1（`releases.raycast.com`，universal）继续为其余机器发版。
  所以两条都是 `channel: .stable` 的 VendorProbe recipe，用新增的 `hostRequirement`
  （`minimumSystemVersion: "26.0"` + `architectures: [.arm64]`）而非 `channel` 区分，
  `variant: "v2"` 保住 v1 的 recipeID/verify 基线。
  **关键实测（2026-08-27）**：两个端点都**不做门控** —— 把 UA 换成 Intel / Sequoia / 浏览器，
  `x.raycast-releases.com` 一律 200 返回 2.0.6.0。所以闸必须记在 recipe 里，不能指望 vendor。
  另：`?version=` 参数只在客户端**落后**时回 200，已是最新则回 **204 No Content**（且只收 4 段版本号，
  v1 的 3 段会 400），所以 probe 一律**不带** `version`。
- ✗ **VLC — Nightly** · 同 `org.videolan.vlc`，nightlies 滚动构建无版本语义，不可区分
  **更正 2026-08-27（§2c）**：这条判断已过期——版本串其实带 `-dev`（`4.0.0-dev`），
  `detect()` 现在能认出这种形状（#93 已解决），只是仓库尚未为它接一条 recipe。
  真正永久挡住的不是检测，是签名：nightly 完全未走 Developer ID
  （`TeamIdentifier=not set`），一键永远过不了 `VendorInstaller` 的 Team 闸。
  见 issue #95、`docs/app-audits/org-videolan-vlc.md`。
- ✅ **Blender — Alpha / Beta / RC** · 已接入（**更正 2026-09-25**：原先这里记为「无检测信号」——信号不在 plist，在主程序里，见 §1 Pattern A\*）。三条轨都读 builder.blender.org 的 daily JSON（每分支只列最新一个构建，按 commit 比：`headBuildPattern` + `BuildLineage.head`）；beta/rc 只在发布周期里存在几周，其余时间是「轨道关闭」而不是失败。一键装 builder CDN 的 dmg（Team 68UA947AUU）。见 `docs/app-audits/org-blenderfoundation-blender.md`。
- ✅ **Figma — Beta** · 已接入（**更正旧判断：不是**应用内 flag）。独立 app：bundle `com.figma.DesktopBeta`、"Figma Beta.app"、独立端点 `desktop.figma.com/mac-arm/beta/`。Pattern A，VendorProbe(`channel: .beta`) + 一键安装（Team T8RA8NE3B7，2026-06-06 真机验证）
- ✅ **GitHub Desktop — Beta** · 已接入（**更正 2026-09-14**：原先这里记为 ✗，与代码矛盾）。同 `com.github.GitHubClient`，beta 由装机版本串 `-betaN` 后缀判轨（`ReleaseChannel.detect` 第 4 步），`Recipes/com-github-GitHubClient.swift` 有 `channel: .beta` 的 `GitHubReleaseRule`（`release-X.Y.Z-betaN`，一键 `GitHub.Desktop-arm64.zip`）和 `?env=beta` 的 changelog，`githubChannelProofs` 锚 `/download/release-…-betaN/`。稳定版从官方下载入口读取 arm64 ZIP。
- ✅ **Longbridge Desktop — Preview** · 已接入。**更正 2026-08-25 那版"已停更"的判断**：那条结论是
  从本机一个旧的 `0.15.0-preview.0` 包倒推的，没打端点；实际 2026-08-26 复核时 preview 轨道是活的。
  独立 bundle `com.longbridge.app.desktop.preview`（"Longbridge Preview.app"），靠 `.preview`
  后缀走 `ReleaseChannel.detect` 规则 2。Pattern A：VendorProbe(`channel: .preview`) + changelog +
  arm64 一键安装，ChannelProof 锚 `/longbridge-desktop/preview/`。
  真机验证 0.19.0-preview.1（75,399,519 B）：arm64、Team 45NG8MW7WK（**与 stable 同一个**，
  满足 VendorInstaller 签名闸）、spctl 判为 Notarized Developer ID。
  两条轨道的 version pattern 互不匹配（stable 的数字后必须紧跟引号，preview 的必须带 `-preview.N`），
  所以就算 bundle id 之外的隔离全失效，跨轨也是 fail-closed。
  **站点状态（下架 ≠ 停产，值得盯）**：`/desktop/release-notes/preview/` 返回 200 但版本列表被清空
  （stable 索引有 48 条链接，preview 零条），`/desktop/preview/` 是 404，`/desktop/` 下载页只挂 stable。
  每版说明页、CDN 清单、DMG 直链都还在。另外 preview 的 asset **不带 `sha256`**（stable 带），
  是清单降级维护的信号。若 preview 真的停产，表现会是 `latest.json` 长期不动 —— 由夜间 `duo verify`
  全量扫描的版本停滞告警兜底，不需要提前拆 recipe。
  **2026-09-14 复测**（只读 GET）：上面两条站点状态都变了——`/desktop/release-notes/preview/` 重新列出
  `v1.0.0-preview.0`、`v1.0.0-preview.1` 两个版本，preview `latest.json`（`1.0.0-preview.1`，2026-09-08 发布）的
  asset 现在也带 `sha256`；`/desktop/preview/` 仍是 404。

### 2026-06-06 渠道扫描确认 — 单 channel / 无 detectable beta

以下 app 经 web 搜索（官网、GitHub、brew cask）**确认无独立 beta/nightly 渠道**，
也**无 app 内可切换的 channel toggle**（或 toggle 不存在/无本地信号）。归入单 channel，
不单独成轨。

- [x] **Alfred** · 已修正（2026-06-07）：Alfred 实际有 **Pre-releases** 开关（v5.5 起）。
  信号：UserDefaults `prereleases` 存于 `~/Library/Application Support/Alfred/Alfred.alfredpreferences/
  preferences/local/<hash>/update/prefs.plist`，值 `1`（Bool）→ `.beta`（Pre-release）。
  已接入 `AlfredChannel`（feed-swap：`general.xml` ↔ `prerelease.xml`），注册到 `ChannelBinding`，
  测试通过。官网“无 beta”是**旧判断**，已更新。
- ○ **Arc** · **有** Early Birds（RC）轨，同 bundle id：RC 包 Info.plist 自带 RC feed，装上后 duo 已跟随。加入要在 `arc.net/earlybirds` 申请，获批后 app 内才出现切换（远端开关 `switch-to-beta-enabled`，推断），偏好观察不到，不做 binding。Dia 是另一独立产品。详见 [审计](docs/app-audits/company-thebrowser-Browser.md)（2026-10-08 更正旧的「无 beta」）
- ○ **Dia** · **有** Early Birds（RC）轨，同 bundle id：RC 包 Info.plist 自带 RC feed（`release-candidate/<UUID>/BoostBrowser-updates.xml`），装上后 duo 已跟随。加入要申请，获批后 app 内才出现切换（远端开关 `switch-to-beta-enabled`，推断），偏好观察不到，不做 binding。与 Arc 不同：Dia 仍在积极开发，RC 领先 stable 一个 minor。详见 [审计](docs/app-audits/company-thebrowser-dia.md)（2026-10-08）
- ✓ **Retty** · `com.retty.app`，GitHub v0.1.0–v0.1.8 仅 stable，macOS arm64，见[审计](docs/app-audits/com-retty-app.md)。
- ✓ **JetBrains Air** · 公开 Public Preview 单轨（releases API `AIR` 全是 `preview`，包内 `SUFeedURL` 指向 `fleet-feed/AIR/eap/…`）；nightly 包共用 `com.jetbrains.air`、`SUFeedURL` 指向 `fleet-feed/AIR/nightly/…`，`detect()` 据此判 nightly，Sparkle 读它自己的 feed，changelog recipe 排除 nightly。应用内有没有切换未验证（要启动 app）。详见 [审计](docs/app-audits/com-jetbrains-air.md)
- ✓ **HandBrake** · snapshots（`HandBrake-snapshots`）同 bundle id、无 app 内 toggle，但**不是**同构建：snapshot 是 master 构建、ad-hoc 签名，Info.plist 自带 `appcast_unstable` feed，通用 Sparkle 已跟随，无需 binding（2026-10-08 更正）
- ✗ **Keka** · 开源 GitHub 有 dev pre-release（`v1.5.2-dev.r5614`），但无独立 bundle id，
  无 app 内 channel toggle；dev 拷贝会被移到下一个 stable，和 Keka 自己的更新器一样（2026-10-08 实测）
- ✗ **Lark** · 无 beta 渠道，官网仅 stable
- ✓ **MonitorControl** · 有隐藏的 `isBetaChannel`（无 UI）→ `allowedChannels ["beta"]`；feed 尚无 beta item。已接 `MonitorControlChannel`（2026-10-08 更正旧的「无 beta 渠道」）
- ✓ **OBS Studio** · 共享 bundle id，Sparkle feed 用 `<sparkle:channel>stable|beta` 分轨。app 内开关：
  设置 → 更新通道写 `~/Library/Application Support/obs-studio/global.ini` `[General] UpdateBranch`
  （预发布版首次运行也会自动写 `beta`）。已接入 `OBSChannel`（2026-10-08，更正旧的「无 toggle」）。
  详见 [审计](docs/app-audits/com-obsproject-obs-studio.md)
- ✗ **Orion** · 无 beta 渠道，官网仅 stable + 各平台 release notes
- ✗ **Proxyman** · 无 beta 轨。设置里有一次性的 HTTP/2 Beta 下载（`proxyman.com/v1/apps/osx/http2-beta`），和同版本 stable 包从外部分不出来，HTTP/2 已在 26.0.0 进 stable，不是一条轨（2026-10-08）
- ✗ **Rectangle** · 开源 GitHub releases，无 beta 渠道（Pro 是付费 tier，非 channel）
- ✓ **iTerm2** · test release：`CheckTestRelease` → bundle 自己的 `SUFeedURLForTesting`；已接 `ITerm2Channel`（nightly 包三个 feed 键都是 nightly，不受影响）。nightly 包自带 nightly feed，通用 Sparkle 已跟随（2026-10-08）
- ✗ **Shottr** · 无 beta 渠道，官网仅 stable
- ✗ **The Unarchiver** · 无 beta 渠道，官网仅 stable
- ✗ **Mirage Client** · 网站不可达（`mirageclient.com` transport error），无法确认
- ✗ **Mirage Host** · 网站 "Coming Soon"（`miragehost.com`），无可用信息

> **IntelliJ IDEA — EAP**：检测已由 ToolboxSource/VendorProbe(`channel: .preview`)覆盖，
> stable changelog 已接。EAP changelog **确认不接**（2026-06-06 复核）：每个 EAP build 的
> JetBrains data-services `whatsnew` 是样板占位（"… EAP N is out! … refer to the release
> notes" + 每 build 不同的 YouTrack 文章链接），无结构化 `<li>` 变更条目；真正变更在
> per-build YouTrack 文章里，而 ChangelogRecipe.source 是固定 URL，架构追不了。EAP probe
> 已设 `changelogURL: jetbrains.com/idea/whatsnew/`，WebView 已兜底，故无需结构化 recipe。

- ✗ **Vivaldi（stable）** · stable 构建只写死 public feed，UI 无渠道开关；预览走独立 bundle id 的 Snapshot（§1 已覆盖）（2026-10-08）
- ✗ **AppCleaner** · feed 0 标签，三个可执行文件无 beta/channel 串，不开源（没找到≠确定没有）（2026-10-08）
- ✗ **Granola** · 端点对任意渠道文件名都 302 到当前版本目录；登录 token 是否分流无法验证（2026-10-08）
- ✗ **TRAE（beta/alpha）** · 客户端有 stable/beta/alpha/dev 质量，公开 API 忽略 `quality`/`channel`，beta 前缀的应用内检查无更新；没找到公开 beta（不等于没有）（2026-10-08）

### Warp 死轨（JSON 仍列但已停更，recipe 已删）

`releases.warp.dev/channel_versions.json` 列 5 轨，但 beta（2024-12 停）、canary
（2022-09 停）早废。`dev.warp.Warp-Beta` / `-Canary` 两个 recipe **已删**——探测只会
拿到数年前的 latest，比干净的 unknown 更糟。bundle-id 后缀仍会给这类安装打 channel 标签
（UI 用），只是没版本源。活跃 3 轨（stable/preview/dev）已接 ✓。

### Windscribe — Beta / Guinea Pig（2026-09-07 **已接入**，本条留作教训）

✅ 两轨都接了：`WindscribeChannel`（`ChannelBinding`，读被 SimpleCrypt 加密的
`engineSettings.updateChannel`）+ 两条读 `ChangeLogs?platform=osx` 的 recipe。
细节在 `docs/app-audits/com-windscribe-client.md`。

**留在 §3 是因为这条判断在同一天里被推翻了两次，而两次都是同一个毛病。**

1. 「无任何检测信号 → Pattern D，勿重开」—— 依据只有**两份**构建（stable 2.24.12 /
   beta 2.24.10）。拿到**五份**（加 guinea pig、feed 外的 2.24.11、以及作为时间对照的
   更早的 stable 2.23.11）之后就翻了：prerelease 构建里有 `WS_ASSERT` 的残留
   （`"Assertion failed! ("` + 194 条内嵌 `__FILE__`），stable 里是 0。
2. 「偏好加密了，读不了」—— 没去读源码。app 是开源的：密钥是
   `global_consts.h` 里的明文常量，SimpleCrypt 是公开的 30 行 XOR，
   而 `updateChannel` 是流里的**第 4 个字段、排在每一个 version 分支之前**，
   所以"厂商 bump 序列化版本我们就静默读错"那句也是错的。

**通用教训**：断言「没有 X」之前先量够；样本是两个的时候，"没找到"和"不存在"分不开。

---

## 已全覆盖的单 channel app（存档参考）

Claude Duet for Mac 的独立客户端跟随包内 Sparkle feed 的正式轨。2026-12-11 首发包和公开 feed 均只见这一轨。见 [Claude Duet 审计](docs/app-audits/com-anthropic-aibo-macOS.md)。

Codiff：stable GitHub Releases 检测、arm64 ZIP 一键安装、源内结构化日志；55 个公开 release 均非 prerelease，数字后缀为历史重打包，未发现其他发布轨（2026-11-16；[audit](docs/app-audits/dev-nkzw-tech-codiff.md)）。

Ollama：Vendor 检查用官方桌面更新 API 的默认端点，传入本机完整版本。官方 Preview 为手动安装入口。macOS 0.40.18 未发现可监听的频道偏好，Preview 端点及 ZIP 由夜扫验证。见 [Ollama 审计](docs/app-audits/com-electron-ollama.md)。

只有 stable、无其它轨需接的：Claude / Codex / ChatWise / Conductor / opencode /
CleanShot(单轨部分) / Shottr / AppCleaner / Unarchiver / ImageOptim / Pearcleaner /
Stats / MacsFanControl / Notion / LibreWolf / Plex / Dropbox /
Orion / VS Code(stable) / Cursor / Slack / 1Password / Sublime（Text/Merge）/
RustDesk / DBeaver / Beekeeper / Macs Fan Control / Alcove /
HandBrake / Keka / Lark / Proxyman / Rectangle /
The Unarchiver 等。

> Alfred 已移出（见 §2  Pattern B/C 接入）。

### 2026-06-07 ChangelogRecipe 批量补全

**已接入结构化 ChangelogRecipe（5 个）：**

| App | bundle id | 源 | 备注 |
|---|---|---|---|
| **Bartender 6** | `com.macbartender.Bartender6` | `macbartender.com/Bartender6/release_notes/` | Next.js 页面，`<h2>` 含 `<!-- -->` 注释；多 section `<h3>` + `<ul>` |
| **Shottr** | `cc.ffitch.shottr` | `shottr.cc/newversion.html` | 静态页面，`<h1>`/`<h3>` 标题 + `<b>` section + `<ul>` |
| **Orion stable** | `com.kagi.kagimacOS` | `orionbrowser.com/updates/orion-release-notes` | 与 RC 同页，stable 条目排除 `RC`/`Beta`（`Orion \d+` 不匹配 `Orion RC…`）|
| **The Unarchiver** | `com.macpaw.site.theunarchiver` | `updates.devmate.com/releasenotes/147/…` | DevMate 页面，`<h2>` + `<strong>` section + `<ul>`，`<hr />` 分隔 |
| **Plex Desktop** | `tv.plex.desktop` | `forums.plex.tv/…/446435.rss` | Discourse RSS feed，`<item>` 内 `<p>Version X.Y.Z…` + `<ul>` |

> **2026-10-10 更正：** 这张表不成立。git 历史里这 5 个（以及下文说的 Sublime Merge / Brave / Alfred）
> 从来只有 VendorProbe 的 `changelogURL`，没有 `ChangelogRecipe`；`com.macbartender.Bartender6` 这个 bundle id
> 在代码里也不存在（Bartender 是 `com.surteesstudios.Bartender`）。现状以 `duo verify` 的 `coverage` 为准：
> 每个有 changelog 页、没 recipe 的 app 都登记在 `CLI/Sources/DuoKit/ChangelogCoverage.swift`，原因逐个对线上页面核过。

**确认不可解析、fallback webview（6 个）：**

| App | 原因 |
|---|---|
| **Arc** | 网页走 Cloudflare 挑战，但 Zendesk API（`resources.arc.net/api/v2/help_center/…/articles/<id>.json`）直接回 JSON；每版只有一段话、补丁版不列，收益低，未做（2026-10-08 更正旧的「403」） |
| **Lark** | `larksuite.com/hc/…` 纯客户端 JS 渲染，无静态 HTML |
| **Mirage** | 仓库 `github.com/EthanLipnik/MirageKit` 0 releases；网站不可达 |
| **Dropbox** | `dropbox.com/release-notes` 按月份/功能组织，无按版本号结构 |
| **Discord** | `discord.com/blog` 混合内容（Patch Notes 与其他文章混排），无专用结构化页面 |
| **Vivaldi** | `vivaldi.com/blog/desktop` 博客列表（Desktop Releases / Updates / Snapshots 混排），非结构化 changelog |

> 所有 5 个新增 recipe 均通过 `ChangelogExtractorTests` fixture 验证（共 73 个测试全部通过）。
> 加上此前已接的 6 个 GitHub releases 型（HandBrake / IINA / Keka / MonitorControl / OBS / Rectangle）
> 及 4 个新增 recipe（Sublime Merge / Brave / Proxyman / Alfred），本次批次 22 个已扫描 app
> 全部完成接入判定。
>
> **2026-10-08 更正：** 上面这句不成立。当时代码里没有 HandBrake / IINA / Keka / MonitorControl / OBS / Proxyman 的 changelog 条目（Rectangle 走 Sparkle inline）。这几个 app 的 recipe 在 2026-10-08 补上，见各自的审计文档。

### 2026-06-07 续 — Changelog 数据结构 section 结构化

- `Changelog.Entry` 新增 `sections: [Section]?` 字段，`Section` 含 `title` + `items`。
- `items` 自动由 `sections` 扁平化，保持向后兼容（旧测试/代码无需重写）。
- `ChangelogRecipe` 新增 `sectionPattern: String?` 字段：当设置时，`ChangelogExtractor`
  先用 `sectionPattern` 把 `body` 拆分为 section，再在每 section 内运行 `itemPatterns`。
  section 匹配需提供 `sectionTitle` 和 `sectionBody` 捕获组。
- `ChangelogEntryView` 已按 `sections` 分节渲染：有 `sections` 时按 section 分组显示
  （section 标题加粗），无 `sections` 时回退到 flat items。
- **已接入 `sectionPattern` 的 recipe（5 个）：**
  - **Bartender 6** — `<h3>` section 分隔（Fixes / New / Top Shelf）
  - **Orion stable** — `<h3>` section 分隔（Improvements and bug fixes / WebKit…）
  - **Orion RC** — `<h3>` section 分隔（Features / Improvements and bug fixes）
  - **The Unarchiver** — `<p><strong>…</strong></p>` section 分隔（Fixed / New）
  - **Shottr** — `<b>` section 分隔（Improvements / Bug Fixes / New Features）
- `swift test` 共 316 个测试全部通过。
