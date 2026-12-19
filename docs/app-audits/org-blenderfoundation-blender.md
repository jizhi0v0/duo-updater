# Blender

## 基本信息
- Bundle ID: `org.blenderfoundation.blender`（正式版、beta、RC、alpha 四种构建相同）
- Team ID: `68UA947AUU`（Stichting Blender Foundation；5.2.2 正式版、5.2.0 beta、5.2.1 RC、5.3.0 alpha 四个 arm64 dmg 均验于 2026-09-25）
- 观测版本: 5.2.2 / 5.2.0 / 5.2.1 / 5.3.0 —— `CFBundleShortVersionString` 与 `CFBundleVersion` 相同，**都不带周期**；`LSMinimumSystemVersion` 5.2.x 为 11.2、5.3.0 alpha 为 13.0；仅 arm64
- 自更新机制: 无（bundle 里没有 `SUFeedURL`、没有 Sparkle）

## 覆盖矩阵

> ✓ = 已接入  ○ = 可接入(未实现)  ✗ = 已调查不可行  — = 不适用

|              | Sparkle | Homebrew | MAS | GitHub | VendorProbe |
|--------------|---------|----------|-----|--------|-------------|
| **stable**   | — | ✓ | — | — | ✓ 镜像 JSON |
| **alpha**    | — | — | — | — | ✓ builder |
| **beta**     | — | — | — | — | ✓ builder（周期外关闭） |
| **rc**       | — | — | — | — | ✓ builder（周期外关闭） |

当前生效源（`UpdateChecker` 优先链中第一个应答的）: brew 装的拷贝是 **Homebrew**；直接下载的拷贝是 **Vendor**（`channel-verify` 实测，见「如何复验」）。

## Channel 详情

| Channel | Bundle ID | 独立/共享 | 检测信号 | 门控方式 | 状态 |
|---------|-----------|----------|---------|---------|------|
| stable  | `org.blenderfoundation.blender` | 共享 | 主程序里没有周期字面量对 | 镜像 JSON / Homebrew cask | ✓ |
| alpha   | 同上 | 共享 | 主程序：`" Alpha"`/`" a"` + 分支 `main` | builder JSON `risk_id: alpha` | ✓ |
| beta    | 同上 | 共享 | 主程序：`" Beta"`/`" b"` + 分支 `blender-vX.Y-release` | builder JSON `risk_id: beta` | ✓ |
| rc      | 同上 | 共享 | 主程序：`" Release Candidate"`/`" RC"` + 分支 `blender-vX.Y-release` | builder JSON `risk_id: candidate` | ✓ |

**检测信号只在主程序里**（`BlenderBuildInfo`）。Info.plist 四种构建一模一样（`CFBundleGetInfoString` 只有版本和日期），所以 `ReleaseChannel.detect` 的所有规则都会把它们读成 stable。源码（`source/blender/blenkernel/intern/blender.cc` 的 `blender_version_init()`）拿 `BLENDER_VERSION_CYCLE` 和字面量比，编译器折叠后只留下选中的那一对，紧挨着它格式化用的两个格式串。四个真实主程序里，`%d.%01d.%d%s%s\0%d.%01d.%d%s` 之前的字符串依次是：

    正式版 5.2.2   .crash.txt · " LTS"
    beta 5.2.0     .crash.txt · " Beta" · " b" · " LTS"
    RC 5.2.1       .crash.txt · " Release Candidate" · " RC" · " LTS"
    alpha 5.3.0    .crash.txt · " Alpha" · " a"

单独的 `" Alpha"` 四个构建里都有（别处用到的），所以只认「格式串前紧挨的一对」。`buildinfo.c` 的全局变量给出日期、UTC 时间、12 位 commit、分支；alpha 从 `main` 出，beta/RC/正式版都从 `blender-vX.Y-release` 出，所以分支只分得出 alpha。同周期但不在该轨分支上的构建（实验分支、PR 构建、本地编译）不给 commit，比较结果是「无法判断」，不会被提示换成 `main` 的最新构建。

所有 stable 线（最新版与各 LTS）共用一个 bundle id：4.5 LTS 的拷贝会被提示升到当前正式版（与 Homebrew `blender` cask 一致）。

## 更新检测
- 源: `VendorProbeSource`（直接下载）、`HomebrewCaskSource`（brew 装的正式版）
- **stable** 端点: `https://mirror.blender.org/release/`，请求头 `Accept: application/json`。先按数字版本选择最高的 `Blender<major.minor>/`，再请求该目录的 JSON，取最高的 `blender-<version>-macos-arm64.dmg` 正式版条目；版本和安装 URL 同取该条目。最高目录没有正式版或请求失败时明确失败，不回退旧目录。读的是人人可手动下载的 GA；LTS 拷贝仍跟随当前正式版。
- **alpha / beta / rc** 端点为 [Blender Daily Builds 的 JSON](https://builder.blender.org/download/daily/?format=json&v=1)。按 `{"url"` 切成条目，匹配 `risk_id`、分支、`darwin`、`arm64`、`dmg`，取最高的 `version`。文件名换代时同一版本可能有两条，按列表顺序取第一条。commit（`hash`）、上传时间（`file_mtime`）和下载地址都取自这条记录。
- **比较** 同一预发布周期内多个构建可能共用版本号。`BuildLineage.head` 比较已装和所选构建的 commit。`UpdateChecker.evaluate` 会过滤版本较低的构建，以及上传时间早于已装拷贝构建时间的条目。
- **周期外**: beta/RC 只在发布周期里存在几周。列表里还有正常形状的 alpha 条目、却没有该轨条目时，`trackClosedPattern` 判为「轨道关闭」，不算失败；列表形状变了则两者都不匹配，照常报 recipe 失败。
- **列表服务端崩溃**: 正文以 PHP 的 `<br />` + `<b>Fatal error</b>:` 开头时，`transientBodyPattern` 判为厂商错误信封（`vendorErrorEnvelope`，infra）：抓取时重试一次，`duo verify` 按 infra 窗口（5 天）才报，PR 上的 `vendorResolvesInstallPlans` 在有新鲜 `lastGoodAt` 时记为 known issue。锚在文档开头，正常列表以 `[` 开头，匹配不到。
- `hostRequirement`: 全部仅 arm64。5.0 起 Blender 不再出 Intel dmg，builder 条目也只读 `darwin`/`arm64`。
- 注意事项:
  - 官网下载页曾被 Cloudflare 以 403 拒绝，stable 探测改走镜像 JSON 的两级目录。子链接仅接受同一根目录下的单个字面目录名；不接受 URL、父目录、编码分隔符、查询串或片段。
  - 下载页上 Windows-arm 那栏的 checksum 链接指向 `blender-5.2.1.sha256`，而按钮已是 5.2.2——页面局部会滞后，所以不接 checksum，只靠 Team ID 签名闸。builder 将 `.sha256` 作为单独文件发布，DMG 条目的 `hash` 是源码 commit，不能用作文件摘要。
  - builder 列表里有陈旧条目（2024 年的 `4.2.0` Windows alpha 还在），按版本取最高会压过它们。
  - 正式版的 `file_mtime` 会晚于构建时间很多（5.2.2 构建于 09-15，文件上传时间 09-25），所以上传时间只作防护，身份一律看 commit。
  - 读主程序的代价：约 350 MB 的主程序冷读约 270–290 ms（debug 构建，从挂载的 dmg 读），之后按 executable 的 size+mtime 缓存，0.3 ms。

## 增量更新（delta / binary patch）

| | 客户端能力 | 服务端实际下发 | 我们能否消费 |
|---|---|---|---|
| 结论 | 无 | 无 | — |
| 证据 | bundle 无 Sparkle / 自更新器 | 下载页与 builder 列表都只有完整 dmg | 无可消费的补丁 |

## Changelog
- 来源: `ChangelogRecipe`
- 跟随 channel: 否
- Recipe 状态: 已有，`sourceTemplate` 按目标版本的 major.minor 取页：`https://developer.blender.org/docs/release_notes/{majorMinor}/`（有可提供的更新时取它的版本，否则取已装版本）。LTS 页（标题与 "was released on" 句都带 `LTS`、没有 Corrective Releases 小节）同样解析；开发中的 minor（"is currently in Alpha/Beta"）解析为零条，回落到嵌入网页。
- `duo verify` 的覆盖：模板 recipe 需要一个版本才能取页；有了 vendor probe 之后，版本可以取自 probe 的结果。

## 一键安装
- 状态: 支持（直接下载的拷贝，四条轨）；brew 装的走 Homebrew
- 格式: dmg，Blender.app 自包含（bundle 外无 helper / launch item），所以 `.dmg` 而不是 `.pkg`
- stable URL: 由获胜 JSON 条目的文件名捕获 major.minor 与完整版本，拼出 `https://download.blender.org/release/Blender{major.minor}/blender-{version}-macos-arm64.dmg`，继续使用官方下载域名和现有签名闸。
- alpha/beta/rc 只从 `https://cdn.builder.blender.org/download/daily/` 取安装包。文件名须包含对应的 `-alpha+main.`、`-beta+vNN.` 或 `-candidate+vNN.`，后接 12 位十六进制 commit，结尾限 `-macos.arm64-release.dmg` 和 `-darwin.arm64-release.dmg`。渠道校验沿用同一组后缀。
- **读的是**: stable 是人人可手动下载的 GA；alpha/beta/rc 是 builder 页面上该轨的最新构建（人人可下，没有灰度）
- stable 已在真实旧版拷贝上验证。Alpha 已在 VM 用签名 CLI 完成同版本跨构建升级。Beta 和 RC 仍待在发构建实装。

## 已知问题
- dev-docs 没有「只列已发布版本」的索引（导航把开发中的 minor 排在最前），所以不走 `indexLinkPattern`，改走按 major.minor 的模板。开发中的 minor（alpha 用户的 5.3）解析为零条，回落到嵌入网页。
- beta 用户在 beta 结束后不会被提示去装 RC 或正式版：每条轨只读自己的构建，跨轨由用户自己决定（`ChannelArtifactProof` 的原则）。
- 周期检测依赖编译器把周期字面量对放在格式串前面。布局变了时，读不到那对就当正式版：预发布拷贝会落到 stable 轨，读成「无更新」而不是被提示降级。

## 夜扫覆盖

`duo verify` 和 `duo verify-install` 直接枚举 Vendor 注册表。四条轨共用 Bundle ID，各自记录检测结果与安装包身份。

| 检测 ID | 安装包检查 ID | 2026-12-19 实测 |
| --- | --- | --- |
| `vendor:org.blenderfoundation.blender:alpha` | `install:vendor:org.blenderfoundation.blender:alpha` | 5.4.0，DMG 身份匹配 |
| `vendor:org.blenderfoundation.blender:beta` | `install:vendor:org.blenderfoundation.blender:beta` | 渠道关闭，未验包 |
| `vendor:org.blenderfoundation.blender:rc` | `install:vendor:org.blenderfoundation.blender:rc` | 渠道关闭，未验包 |
| `vendor:org.blenderfoundation.blender:stable` | `install:vendor:org.blenderfoundation.blender:stable` | 5.3.1，DMG 身份匹配 |

## 建议下一步
Beta 和 RC 恢复发布后，复验对应渠道的安装包和真实旧版升级。

## 如何复验

    swift run --package-path application-test channel-verify <blender dmg> --expect <stable|alpha|beta|rc>
    duo verify --only blender

2026-09-25，四个真实 arm64 dmg，`channel-verify`（生产的 `BlenderBuildInfo` + `VendorProbeSource` + `UpdateChecker.check()`）：

    dmg                                   周期     分支                   commit        构建时间(UTC)         判定     结果
    blender-5.2.2-macos-arm64             release  blender-v5.2-release   d13f752e3b9c  2026-09-15 01:49:19  stable   下载页 5.2.2，up to date，winning source Vendor
    5.3.0-alpha+main.425ab43ad645         alpha    main                   425ab43ad645  2026-09-25 01:35:56  alpha    builder 头 425ab43ad645，up to date
    5.2.0-beta+v52.4481d59ccf4e           beta     blender-v5.2-release   4481d59ccf4e  2026-07-08 01:34:43  beta     beta 轨关闭（当天无 beta 条目）
    5.2.1-candidate+v52.5adcd79a574f      rc       blender-v5.2-release   5adcd79a574f  2026-08-24 01:31:02  rc       rc 轨关闭（当天无 candidate 条目）

stable 一键安装实跑（2026-09-25）：官方 `blender-5.2.1-macos-arm64.dmg` 里的 Blender.app 放到 `~/Applications`，`duo check` 给出 `5.2.1 → 5.2.2 [Vendor, in-place]`；`duo install … --yes` 用时 52 s（备份 5.2.1 → 下载 → 解包 → 验签 → 安装）。装完的 bundle 为 5.2.2，commit `d13f752e3b9c`，Team `68UA947AUU`，`codesign --verify --deep --strict` 通过，`spctl` 为 Notarized Developer ID；复查为 up to date，`duo backups` 有 5.2.1 的回滚点。

同一天在只有 Info.plist + 按真实布局写的主程序字节的桩 bundle 上（打真实 builder 列表）：commit `3bcf2d172c1f`、构建于 09-24 → `UPDATE 5.3.0 (3bcf2d172c1f) → 5.3.0 (425ab43ad645)`，下载 builder CDN 的 dmg；另一个 commit、构建于头的上传时间之后 → up to date。`duo verify --only blender`：stable ✓、alpha ✓、beta 与 rc 为 `-`（"no current build on the … track"）、changelog ✓。

## 历史与实测

从 recipe 注释迁出（2026-09-14）。正文逐字，只去掉了行首 `// `；每组标明出处。

### Recipes/org-blenderfoundation-blender.swift — ChangelogRecipe（钉在一个版本上的发布说明页）

转引自 recipe 注释，未复测。整段原文。括号里的 "(5.3 Alpha, 5.2 Beta)" 与 "the latest RELEASED minor" 迁移时都已不成立：5.2 LTS 已发布，`source` 仍钉在 5.1（见下面的更正）。代码里去掉了括号里的版本，并把 "version-pinned to the latest RELEASED minor; bump it when a new Blender ships" 改成 "version-pinned to a RELEASED minor"，另加一句警告：只把钉的版本改到 5.2 解析出 0 条、面板静默退回内嵌网页；recipe 改好之前，5.2 用户看到的是 5.1 的说明。原句没写日期，引入它们的提交是 `599e8dde`（2026-06-04）；其余原样，重新折行。

Blender — developer.blender.org/docs/release_notes/<major.minor>/ is the
clean per-version notes page (the blender.org/download marketing pages are
sprawling splash pages with no parseable block). Each page is an <h1>
"Blender 5.1 Release Notes", a <p>"Blender 5.1 was released on DATE."</p>,
then module-section <ul>s and Compatibility/Bugfixes lists up to the
"Corrective Releases" heading. We surface a COARSE summary (changed-module
list + compat/bugfix bullets). Requiring the literal "was released on" is a
GUARD: the dev-docs nav lists in-development versions first (5.3 Alpha,
5.2 Beta) whose intros read "is currently in Alpha/Beta" and so DON'T
match — yielding zero entries (safe embed fallback) rather than a partial
changelog. URL is version-pinned to the latest RELEASED minor; bump it when
a new Blender ships (same as the old Warp/Ghostty version-pins) — Blender
exposes no released-only index to follow.

更正 2026-09-14（13:59–14:01 UTC，只读 GET，Safari UA，不跟随重定向）：`developer.blender.org/docs/release_notes/5.2/` 200，`<h1>` 是 "Blender 5.2 LTS Release Notes"，正文 "was released on July 14, 2026"；`/5.3/` 的 `<h1>` 是 "Blender 5.3 Release Notes"，正文 "Blender 5.3 is currently in"；`/docs/release_notes/` 的导航依次列 5.3、5.2 LTS、4.5 LTS、5.1、5.0。recipe 的 `source` 仍是 `/5.1/`（`Recipes/org-blenderfoundation-blender.swift:27`）。只把钉的版本改成 5.2 会得到 0 条，原因有三处，都是在 13:59 UTC 取回的 5.2 页上用本地 Python 按 recipe 的 `entryPattern` 复算的：(1) `<h1>` 是 "Blender 5.2 LTS Release Notes"，而 pattern 要求 `Blender\s+<version>\s+Release Notes`；(2) 引言是 `<p>Blender 5.2 LTS was released on July 14, 2026.`，而 pattern 要求 `Blender\s+[\d.]+\s+was released on`；(3) 页上没有 `id="corrective-releases"` 的 `<h2>`（5.1 那页有 1 个，5.2 那页 0 个；5.2 的 `<h2>` 只有 `compatibility` 与 `bugfixes`），而 body 的 lookahead 要求它。

### Recipes/org-blenderfoundation-blender.swift — ChangelogRecipe 从钉 `/5.1/` 改为 `{majorMinor}` 模板

2026-09-14，只读 GET，Safari UA。在上面「更正」之外补两处代码事实：版本窗口（`minimumAppVersion` / `belowAppVersion`）两个都没设，所以 `ChangelogRecipeSelection` 对任何版本都选中这条 recipe，5.2 用户看到 5.1 的说明时没有任何警告；`verify/baseline.json` 记着 `lastGoodVersion` 5.1，而 `Verify.sweepChangelog` 的 lag 检查要一个版本来比，Blender 没有 vendor/GitHub 源，版本只能来自扫描到的 Blender 拷贝，所以只在装了 Blender 的机器上才会触发。

逐页取回的结构（`<h1>` / 发布句 / `<h2 id>`）：

    5.1  "Blender 5.1 Release Notes"      "Blender 5.1 was released on March 17, 2026."       compatibility, bugfixes, corrective-releases
    5.2  "Blender 5.2 LTS Release Notes"  "Blender 5.2 LTS was released on July 14, 2026."    compatibility, bugfixes
    5.0  "Blender 5.0 Release Notes"      "Blender 5.0 was released on November 18, 2025."    compatibility, bugfixes, corrective-releases
    4.5  "Blender 4.5 LTS Release Notes"  "Blender 4.5 LTS was released on July 15, 2025."    compatibility, bugfixes
    4.2  "Blender 4.2 LTS Release Notes"  "Blender 4.2 LTS was released on July 16, 2024."    compatibility
    5.3  "Blender 5.3 Release Notes"      "Blender 5.3 is currently in Alpha until September 30, 2026."  compatibility

旧 `entryPattern` 在这些页上用 Python 复算：5.1、5.0 各 1 条，5.2、4.5、4.2、5.3 都是 0 条。上面「更正」列的三处原因缺一个都不行：前两处加上可选的 `LTS` 仍是 0 条，lookahead 再接受 `</article>` 才是 1 条。所以旧注释那句 "has to be bumped by hand" 照做，结果是静默的零条回落。LTS 页的修复列表在单独的 LTS 页上（5.2 页正文指向 `blender.org/download/lts/5-2/`），这就是它没有 Corrective Releases 小节的原因。

新 recipe 走生产路径 `ChangelogService.loadDiagnostic`（15:24 UTC，打真实页面）：

    5.2.1  → /5.2/  1 条  5.2  July 14, 2026      24 项
    5.1.2  → /5.1/  1 条  5.1  March 17, 2026     24 项
    5.0.1  → /5.0/  1 条  5.0  November 18, 2025  31 项
    4.5.3  → /4.5/  1 条  4.5  July 15, 2025      22 项
    4.2.14 → /4.2/  1 条  4.2  July 16, 2024      15 项
    5.3.0  → /5.3/  0 条
    (无版本) → source /5.2/  1 条  5.2

`BlenderChangelogRecipeTests` 的 5.1、5.2、5.3 fixture 是这次取回页面的 `<h1>` … `</article>` 切片。

### Recipes/org-blenderfoundation-blender.swift — VendorProbeRecipe（下载页）

2026-09-25，只读 GET，Safari UA。`www.blender.org/download/` 200（71471 字节，未压缩），macOS 链接两处，都是 `/download/release/Blender5.2/blender-5.2.2-macos-arm64.dmg/`，`versionPattern` 取出 `5.2.2`，与 5.2.2 dmg 的 `CFBundleShortVersionString` 相同。`download.blender.org/release/` 的目录列表最高到 `Blender5.2/`；`Blender5.0/`、`Blender5.2/` 只有 `-macos-arm64.dmg`，`Blender4.5/` 最高 `blender-4.5.14-macos-{arm64,x64}.dmg`。Homebrew `blender` 与 `blender@lts` cask 当时都是 5.2.2，`auto_updates` 未设。`BlenderProbeRecipeTests` 的 fixture 是这次取回页面的两段原文切片。

### Recipes/org-blenderfoundation-blender.swift — alpha / beta / rc（builder 列表）与 `BlenderBuildInfo`

2026-09-25，只读 GET，Safari UA。`builder.blender.org/download/daily/?format=json&v=1` 200，81139 字节，131 个对象，4 空格缩进，字段顺序固定（`url, app, version, risk_id, branch, patch, hash, platform, architecture, bitness, file_mtime, file_name, file_size, file_extension, release_cycle`）。`darwin`/`arm64`/`dmg` 的条目：4.2.23、4.3.2、4.4.3、4.5.14、5.0.1、5.1.2、5.2.2 为 `stable`，5.3.0 为 `alpha`（`main`，`425ab43ad645`，`file_mtime` 1790305104）；没有 `beta` 或 `candidate`。列表第一个对象是 2024 年的 `4.2.0` Windows arm64 alpha。`/download/daily/archive/?format=json&v=1` 200，1162454 字节，1856 个对象，最早 2026-06-18，`file_mtime` 不单调；其中 `darwin`/`arm64`/`dmg` 有 85 个 alpha、19 个 beta（v52）、5 个 v52 candidate、4 个 v45 candidate、2 个 v42 candidate，不含当前的 `425ab43ad645` 和 `d13f752e3b9c`。

构建时间与上传时间：alpha `425ab43ad645` 构建 01:35:56、上传 02:58:24；beta `4481d59ccf4e` 01:34:43 / 02:40:54；RC `5adcd79a574f` 01:31:02 / 02:37:35（都是 UTC，间隔约 1 小时，说明主程序里的构建时间是 UTC）。正式版 `d13f752e3b9c` 构建于 09-15 01:49:19，列表里的 `file_mtime` 却是 09-25 02:35:40。archive 里 4.5.13 candidate（`bf319e10923f`）上传于 08-24 01:46:32，晚于 5.2.1 RC `5adcd79a574f` 的构建时间 01:31:02——只靠时间闸挡不住跨线降级，marketing 闸才挡得住（`BlenderBuilderTrackTests.aCandidateOfAnOlderLineIsNeverOffered`）。

主程序字节（四个 dmg 挂载后用 mmap 读）：`\0%d.%01d.%d%s%s\0` 各出现一次，前面紧挨的字符串见上文「Channel 详情」；`\0 Beta\0` 只在 beta 里、`\0 Release Candidate\0` 只在 RC 里，`\0 Alpha\0` 四个都有（alpha 里紧挨格式串，其余在别处）。`buildinfo.c` 的布局：`<date>\0<time>\0<commit>\0` + 7 字节对齐填充 + 8 字节 `build_commit_timestamp`（5.2.2 为 `3e 0f a8 6a 00 00 00 00`）+ `<branch>\0Darwin\0Release`；`\0Darwin\0` 在 5.2.2 里只出现一次。最初按「相邻字符串」往回读，被那 8 字节整数挡住，读不出 commit——所以现在先取 `Darwin` 前的分支，再在分支前 96 字节里找 `date\0time\0commit\0`。

新守卫的变异验证（每条改掉后跑 `BlenderBuilderTrackTests` + `BlenderBuildInfoTests`）：去掉 marketing 闸、去掉时间闸、去掉 `unlistedIsOlder`、去掉 lineage 分支里的「vendor 为空 → unknown」、去掉 alpha 的 `main` 分支检查、去掉 `" LTS"` 跳过、让 probe 不把 head 放进 `version`——七条都有测试变红，恢复后全绿。

复核 review 列出的外部断言（2026-09-25，PR #869 第 1 轮）：`download.blender.org/release/Blender5.0/`、`5.1/`、`5.2/` 三个目录的 macOS 文件全是 `-macos-arm64.dmg`（2、3、3 个），没有 x64；builder 的 `blender-5.3.0-alpha+main.425ab43ad645-darwin.arm64-release.dmg.sha256` 内容是 64 位 hex；四个主程序里 commit 与分支之间都是 7 字节 0 填充 + 8 字节 `build_commit_timestamp`（小端，5.2.2 / 5.2.0 beta / 5.2.1 RC / 5.3.0 alpha 分别为 2026-09-14 15:14、07-08 00:32、08-22 07:09、09-24 20:24 UTC，都早于各自的构建时间）。「列表会滞后」没有观测到，代码与本文都已改写为防护措施。

复核第 2 轮 review（2026-09-25）：stable 一键实跑的数字出自本会话在真实拷贝上跑的 `duo check` / `duo install` / `codesign` / `spctl` 原始输出。alpha 的上传时间此前写成「每天约 02:30–03:00 UTC」，按 archive + daily 列表复算后更正：86 个里 81 个在 02:30–03:15 UTC，另外 5 个在 07-24 10:18、07-28 07:53、09-04 18:01、09-10 22:02、09-18 03:16；有 17 天没有 alpha，3 天有两个。

复核第 4 轮 review（2026-09-25）：「列表长期保留每个分支最新的 Mac 构建」改为直接看 Mac 条目，而不是从 Windows 条目推断。当天的 daily 列表里 `darwin`/`arm64`/`dmg` 条目有 `v43` 的 4.3.2（`32f5fdce0a0a`，上传于 2025-01-10）、`v44` 的 4.4.3（`802179c51ccc`，2025-05-13）、`v50` 的 5.0.1（2026-02-06）——这几个分支早已不再出构建，条目仍在。

### Recipes/org-blenderfoundation-blender.swift — ChangelogRecipe 不再提供给 alpha / beta 拷贝

实测 2026-10-09：本机装的 Blender 是 5.3.0 alpha（`CFBundleShortVersionString` 5.3.0，可执行文件里有 `alpha`），
Detection recipes 列表显示 `fetched developer.blender.org but extracted no entries`。只读 GET 三页，Python 按同一正则复算：

    /5.1/  "Blender 5.1 was released on March 17, 2026."       1 条  24 项
    /5.2/  "Blender 5.2 LTS was released on July 14, 2026."    1 条  24 项
    /5.3/  "Blender 5.3 is currently in Alpha …"               0 条

所以 recipe 本身没坏：5.3 alpha 的目标页就是开发中的那页，"was released on" 守卫按设计让它零条、回落嵌入网页，但每次零条都被
`ChangelogService.recordHealth` 记成一次 miss。alpha / beta 拷贝的目标 minor 总是开发中的那个，这条 recipe 在它们身上只会 miss，
于是加 `excludedChannels: [.alpha, .beta]`：这些拷贝拿不到 recipe，直接嵌入网页，与原来的回落结果相同，只是不再报 miss。
同日 builder 列表（`?format=json&v=1`）里 darwin dmg 的预发布条目是 `5.3.0 beta v53` 与 `5.4.0 alpha main`；本文记过的 beta 也都是
`X.Y.0`（5.2.0 beta）。

RC **不排除**（PR #1086 第一轮 review 指出）：Blender 也给已发布 minor 的修正版出 candidate（本文记过 `5.2.1-candidate+v52`、
4.5.13 candidate），这类拷贝取 `/5.2/`、`/4.5/` 页，能解析（上文生产路径表：`5.2.1 → /5.2/ 1 条 24 项`）。只有新 minor 的
`X.Y.0` RC 仍会由守卫解析为零条、在 RC 期间报 miss。`AppScanner` 用 `BlenderBuildInfo` 从可执行文件读出周期并置为权威 channel，
所以这条拷贝走到查找时是 `.alpha`。正式版与读不出周期的拷贝照旧拿到 recipe，守卫仍然兜底。

### Recipes/org-blenderfoundation-blender.swift — builder 列表的 PHP fatal 记为厂商错误信封

2026-10-15 约 09:00 UTC 起（nightly 的 `lastGoodAt` 是 08:33:04Z），`https://builder.blender.org/download/daily/?format=json&v=1` 返回 HTTP/2 200、`content-type: application/json`、590 字节的 PHP fatal（`Call to undefined method BuildsRenderer::getFileNameURL()`，栈里是 `renderJSON('1')`）；`v=2` 与 `archive/?format=json&v=1` 同样 590 字节，HTML 页 `/download/daily/` 正常（267016 字节，列着 5.4.0 alpha、5.3.0 beta、5.2.3 candidate）。三条轨都报 `versionPatternNoMatch`，PR 的 `test` 全红：`excusesVendorOutage` 对 pattern miss 只在 Balrog 停发时豁免。经用户同意，三条 builder 轨声明 `transientBodyPattern` `\A\s*<br />\s*<b>Fatal error</b>:`，`excusesVendorOutage` 豁免 `vendorErrorEnvelope`（仍要求 5 天内的 `lastGoodAt`）。`BlenderBuilderTrackTests` 用原样抓下的正文钉两个方向（崩溃正文匹配、三份真实列表都不匹配、也不判为轨道关闭），并经 `VendorProbeSource` 实跑：重试一次后为 infra。

### 2026-11-15 — stable 改用镜像 JSON 两级目录

`www.blender.org/download/` 的版本探测 GET 返回 403；`mirror.blender.org/release/` 与 `Blender5.3/` 的 JSON 均返回 200，最高目录为 5.3，正式版 arm64 文件为 `blender-5.3.0-macos-arm64.dmg`。使用 `versionedDirectory` 模式，保留 alpha/beta/RC 的 builder 端点、LTS 跟随当前正式版的政策和官方 DMG 安装路径。离线测试覆盖目录数值排序、同一条目的版本/安装 URL、preview/Intel 排除、子目录失败不回退、两次请求的缓存策略和恶意子链接拒绝。

独立 macOS 27.2 arm64 VM：真实官方 5.2.2 拷贝，旧 CLI 返回 HTTP 403；新 CLI 检测 5.3.0 / Vendor / in-place。安装后的应用用普通 Update 按钮完成 5.2.2 → 5.3.0，事件 `client: app` / `applied: true`，复查 up-to-date；最终包 strict 签名与 Gatekeeper notarization 均通过，Team 68UA947AUU。完整官方 DMG 身份验证 1 ok / 0 warn / 0 failed。原生 5.3 更新说明和安装前后截图、原始日志见 [验证记录](../../verify/blender-mirror/README.md)。

### 2026-12-19 — Daily Builds 的 macOS 文件名

官方列表先列出 5.4.0 Alpha 的 `8c484e5aec52-macos.arm64-release.dmg`，后面仍有 `e7f0c6a48a81-darwin.arm64-release.dmg`。两条的 `platform` 都是 `darwin`。原规则识别了前者的版本和 commit，却无法解析它的安装包。两个地址均返回 HTTP 200。Beta 和 RC 当日没有在发构建，新后缀在这两个渠道用历史条目改名验证。

本机用签名 Release CLI 运行 `duo verify --only org.blenderfoundation.blender --no-installed` 和 `duo verify-install --only org.blenderfoundation.blender --full`。用夜扫身份与基线文件的临时副本比对。Alpha 下载地址精确匹配新条目，DMG 大小为 332,837,627 字节。正式版 5.3.1 也通过身份核验。

macOS VM 用同一 CLI 对独立的官方 5.4.0 Alpha 拷贝执行 `duo check`、`duo install --route vendor` 再复查，构建从 `e7f0c6a48a81` 更新为 `8c484e5aec52`，复查为已是最新。更新后的签名、Bundle ID、Team ID 和公证检查均通过。
