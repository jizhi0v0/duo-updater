# App Audit Index

Per-app audit checklist. Run `/app-audit <App>` for each, then check off.

> `P` = VendorProbe, `G` = GitHub, `C` = Changelog, `B` = ChannelBinding, `S` = Sparkle(auto)

## 从 recipe 注释迁出的历史

`DuoUpdaterCore/Sources/DuoUpdaterCore/Recipes/<family>.swift` 的注释只留**当前契约**；
带日期的验证记录、事故经过、实测、否决过的方案搬进该 family 的审计文档。步骤与
[`docs/engine-notes/README.md`](../engine-notes/README.md) 的
「Checklist for migrating a comment here」相同——(a)/(b)/(c) 三类、搬之前复核、
留回链、grep 副本、跑检查——**照那份清单走**，这里只写 recipe 这边的约定。

- **留下（a）**：pattern 为什么这样锚、版本方案的坑、为什么不跟重定向、某个字段是什么意思、
  下一个改它的人不知道就会改坏的东西。**搬走（b）**：带日期的验证记录（"Verified 2026-08-09
  by mounting the dmg…"）、事故时间线、实测数字、否决方案和它的实验、"2026-xx 查过：没有
  changelog 页"。**（c）**：对照**当前代码**（不是对照日期）已经不成立的——改正或删掉，
  理由写进 PR，**不许当成真话搬进历史**。
- **以句子为单位。** 以实测为主语的句子（"Measured …"、"Verified …"）整句搬走；契约和实测
  缠在同一句、拆开就得改写的，整句留下。**含日期或数字不等于该搬**——下面五条先于它：
  - **结论留下，只搬测量。** CapCut 的 "only the beta recipe is exposed to this"、Windscribe 的
    "`duo verify` pays all three" 留在代码；桶的表格、字节数、日期进历史。拆出结论需要改几个字
    时可以改（记账 diff 里逐条可见），历史里保留原段落全文（见下面补充第 3 条）；整段原样留在
    代码里、一句都没搬也没改（只加 "e.g." 标记不算改）的段落，不进历史。
  - **更正跟着它更正的说法走。** 注释写着"X 以前成立、现在不成立"时，在同一个 PR 里把代码里
    （以及复述它的测试注释里）的旧说法改掉，不许只把更正搬走、把旧说法留下。反例：第一版把
    CapCut「`capcutpc_beta` 的坑已不存在」那段搬进历史，代码和 `CapCutProbeRecipeTests` 里剩下的
    却是 "TRAP" 和 "returns NOTHING here"。
  - **"错改今天也能过"的警告留下。** Windscribe 的 "Adding an alternation there looks like it
    works — today it returns 2.24.12"、"so the bug would look like a pass"。
  - **（c）类改写是新断言。** 它要的证据和任何新断言一样：注释里点出让它成立的符号，PR 里给
    file:line，并写明成立条件。反例：第一版 Windscribe 写"`duo verify` files an installed copy
    under its resolved channel"，没写读不到偏好时（文件缺失、解不出、resolver 超时）那份拷贝仍按
    stable 归档。
  - **没写日期的数字，先分示例还是现状。** 用来展示格式或形状的（示例）留在代码里、标成示例
    （"e.g."），比如 Canva 注释里说明 feed 与 bundle 是同一个字符串的 `1.124.0`；断言“现在是怎样”的
    （现状：条数、“最新是 X”、“N 个条目”）连同引入它的日期搬进历史，代码只留结论，比如 1Password
    的 "item 1 of 89"。现状数字而契约又依赖它仍然成立的，按（c）处理：复测，或改写成不依赖具体值
    的说法。
- **搬完单独重读 Swift 文件。** 不看历史、只读留下的注释：每句仍为真（留下的 "today"、"which it
  is today" 也要核——CapCut 那句 "stable is 9.3.0 — which it is today" 在重读时已经不成立），
  没有悬空的 "see below"、"that"、"the question"。
- **接收位置**：`docs/app-audits/<family>.md` 末尾的固定标题 `## 历史与实测`（逐字，
  `scripts/check_app_audits.py` 认这一整行）。`<family>` 是 recipe 文件名去掉 `.swift`，
  一个 family 一份——family 里另一个 app 有自己的审计时也一样，历史进 family 那份，
  需要时再链过去。
- **格式**：每组搬出的注释前一行来源 `### Recipes/<family>.swift — <哪条 recipe / channel>`，
  下一行按 engine-notes 清单第 2 步标注 `转引自 recipe 注释，未复测。`（真复测过的写复测日期和
  结果，与转引分开写）。正文**逐字、保留原语言**（翻译就是改写）：每行去掉行首 `// `，保留原
  换行；原注释里缩进的摘录用 ```` ``` ```` 围起来。历史是注释当时的带日期快照，不跟代码同步：
  它和代码里留下的结论重复是无害的，代码以后变了而历史没跟着变也是预期的，不算漂移。
- **机器状态**：本目录的 `MACHINE_STATE` 规则同样管搬过来的句子。描述"那台机器装了/没有什么"
  的句子改成针对那份拷贝的说法（"the machine measured on 2026-08-27 had …"），不加豁免。这是
  历史正文里唯一允许的改写，PR 里逐条列出。
- **代码里的回链**：恰好一行 `// History: docs/app-audits/<family>.md#历史与实测`，放在 family
  第一个注释块的开头，或它关心的那条 entry 正上方。
- **还没有审计的 family**：新建仅含历史的文档——标题、一句"这不是审计，覆盖情况未审"、
  `## 历史与实测`。登记在下面索引的「仅迁出历史（未审计）」一节，**永远不打勾**；日后真审计了
  再挪到对应分类。
- **检查**：`check_app_audits.py` 要求每个回链指向 git 跟踪的文件、文件里有那一行标题、
  `Recipes/` 里的回链文件名等于所在 family，并且每个带 `## 历史与实测` 的文档至少被一个回链
  指着。它不判断搬的对不对——那是 PR 里的逐块分类表和注释行数记账（迁移前/后注释行数、
  审计新增行数）要回答的。`check_recipe_snapshots.py` 扫描 `Recipes/` 下每个 family（包括新
  family）的当前注释，拦带日期的实测（形状清单和豁免见脚本）。
- **补充七条**（#615 三轮复审的教训，上面各条没有覆盖到的）：
  1. **机器状态怎么划**：拿身份、Team 或 bundle 和"被更新的那个 app"比较的措辞原样保留
     （"matching the install"、"the installed copy's team"、"same Team as the installed app"）。
     某一台机器上的**具体值**——版本号、build、路径、某个文件在或不在——是机器状态，要改写，
     哪怕它挂在 "installed" 这个词上（"the installed 1.27.0 commit"、"the installed version"）。
     这条管的是某台机器被观测到有什么：假设场景里的泛称（"an update against an installed 2.9.x"）、
     引用的工具输出（"remote is BEHIND the installed copy"）、同一版本每份拷贝都一样的属性
     （"this bundle's own build date"、某版本报出的 build 号、某个字段的格式）都不是机器状态，原样
     保留。一句里两样都有时，只改"那台机器装的是哪个版本"那一半；拿不准时原样保留。
     **来源标注只说改了哪一类**（例如「改写了一处本机状态措辞：具体版本号」），不以任何语言复述
     被替换掉的短语——翻译过来的引用也算引用。
  2. **从厂商现状句里删掉日期或 "when checked"，就造出了一句无时间的断言，按（c）处理**：先复测，
     或者把日期留着。反例：#615 第一版从 Gemini 的 "(302 → /sorry, observed 2026-08-16)" 里删掉
     日期，剩下 "the download page answers a plain fetch with Google's bot challenge (302 → /sorry)"，
     而那页复测时回的是 404。
  3. **一段里只要有一句被搬走或被改写，历史里就放这一段的整段原文**，不是只放那一句；同一段里
     仍原样留在代码的句子也跟着出现在历史里——历史是带日期的快照，这种重复是有意的。只有整段
     原样留在代码里的段落不进历史。只加一个 "e.g." 标记不算改写，不进历史——但只限本来就是示例形状
     的数字；描述当前状态的数字照旧按上面「数字」那条带日期搬走。任何改写或任何（c）更正都把整段原文
     送进历史；有复测或更正说明的，另起一行写在后面。
  4. **grep 副本的范围是整个仓库**，只排除各审计文档里的 `## 历史与实测` 一节、`CHANGELOG.md`、
     `changelog/`、`verify/baseline.json`，以及测试 fixture 和抓下来的响应体——它们是历史记录或数据，
     不是断言。（以前列过一份目录清单，漏了 `Recipes/` 以外的 `Sources/`、`CLI/` 和别的 family
     的审计文档。）
  5. **改索引、台账或 skill 的某一行时，核这一行其余的说法**：在本批范围内的一起改，不在的列进 PR
     的 Found in passing。
  6. **改写里的量词**（"a few"、"ONE"、"all"、"never"）必须和历史里记下的计数一致。
  7. **改过的注释行按周围行的宽度重新折行。**

---

## Command-line tools

- [x] [**Microsoft Freehand CLI**](com-microsoft-freehand.md) · 官方 Git 安装 · uv 管理、分支版本检测、原位更新及 GitHub 发布说明 · 2026-12-11

- [x] [**CodeGraff CLI**](graff.md) · Apple Silicon `graff` · GitHub Stable / Beta、发布说明、校验后原位更新 · 2026-12-10
- [x] [**nanoattention**](nanoattention.md) · Apple Silicon `nano` · GitHub、发布说明、校验后原位更新 · 2026-12-10
- [x] [**Antigravity CLI**](antigravity-cli.md) · 独立版 `agy` · 官方 manifest、内置一键更新、结构化日志、品牌图标 · 2026-11-21
- [x] [**fix-storage**](fix-storage.md) · 官方脚本默认安装 · GitHub 稳定版检测、结构化日志、手动更新 · 2026-11-21
- [x] [**nospeaker**](nospeaker.md) · 官方脚本默认安装 · GitHub 稳定版检测、结构化发布说明、签名校验后原位更新 · 2026-11-23
- [x] [**kido**](kido.md) · 独立 CLI · GitHub 稳定版检测、结构化发布说明、厂商升级命令 · 2026-11-28
- [x] [**nui**](nui.md) · 独立 CLI · GitHub 稳定版检测、发布说明、官方归档校验后原位更新 · 2026-11-30
- [x] [**Gemini API CLI**](gemini-api.md) · 独立 CLI · GitHub 稳定版检测、发布说明、同架构校验后原位更新 · 2026-12-01
- [x] [**Lore CLI**](lore-cli.md) · Apple Silicon 独立 CLI · GitHub 稳定版检测、发布说明、Epic 签名校验后原位更新 · 2026-12-02
- [x] [**Douyin Open CLI**](douyin-open-cli.md) · 官方脚本安装 · 官方版本接口、厂商更新指南 · 2026-12-04
- [x] [**img-cli**](img-cli.md) · Apple Silicon 独立 CLI · GitHub 稳定版检测、发布说明、原位更新 · 2026-12-05

## Multi-channel families (audit covers all channels)

- [x] [**DBX**](com-dbx-app.md) · P(stable/beta) B · 按渠道选择 ARM64 整包，按完整每日构建识别晋升版本 · 2026-12-27
- [x] [**Unic Desktop**](app-uniclipboard-desktop.md) · P · Stable / Alpha，签名整包更新 · 2026-12-25
- [x] [**MusicFree**](fun-upup-musicfree.md) · G C · GitHub releases, opt-in digest updates and structured notes with manual beta upgrades · 2026-12-14
- [x] [**Screen Studio**](com-timpler-screenstudio.md) · `com.timpler.screenstudio` — P+C · Electron stable 与 Native beta 同 ID、分轨更新 · 2026-12-10
- [x] [**Recordly**](dev-recordly-app.md) · G(stable/beta) · 官网 ARM64 DMG、更新检测与结构化日志 · 2026-12-05
- [x] [**Wox**](com-github-wox.md) · P(stable/beta) C · 官方 ARM64 DMG、结构化日志，便携数据换包受保护 · 2026-12-05

- [x] [**QSpace Pro**](com-jinghaoshe-qspace-pro.md) · `com.jinghaoshe.qspace.pro` — P+C · 官网 stable 检测与版本化 DMG，stable/Beta 逐版日志 · 2026-12-05

- [x] [**Sill**](me-saffer-sill-mac.md) · `me.saffer.sill.mac` — G(stable) P C(nightly) · 官方 ZIP，滚动 nightly 验签并比较 build；早期未标记副本只认已知的正式发行构建 · 2026-12-04
- [x] [**Pareto Security**](niteo-co-Pareto.md) · `niteo.co.Pareto` — G(stable/beta) · 官网直接发行 universal DMG，按应用 Beta 偏好选版，VM 实测一键 1.49.0 → 1.50.0、重启和五项结构化日志；已启用的特权检查可能需在应用中重新授权 · 2026-11-28
- [x] [**Rune Player**](ci-not-rune.md) · `ci.not.rune` — G(stable/alpha) C · 官方 universal DMG，按实际 bundle 版本分流 · 2026-11-28

- [x] [**Xmind**](net-xmind-vana-app.md) · `net.xmind.vana.app` — P(stable/beta) C · 官网两轨 versioned DMG 与结构化日志 · 2026-11-28

- [x] [**CleanClip**](com-antiless-cleanclip-mac.md) · `com.antiless.cleanclip.mac` — G(stable/beta) C · 官网两轨 universal DMG 与结构化日志 · 2026-11-28

- [x] [**Zeabur Desktop**](com-zeabur-oss-desktop.md) · `com.zeabur.oss.desktop` — G（Stable / Beta 含 RC，arm64 DMG 一键更新，预发布可晋升到 Stable）· 2026-11-23
- [x] [**Athas**](com-code-athas.md) · `com.code.athas` — P(stable/beta) C · 两代共用官方更新 API。参与 Beta 的 Homebrew 副本跟随厂商渠道 · 2026-11-23
- [x] [**Private Internet Access**](com-privateinternetaccess-vpn.md) · `com.privateinternetaccess.vpn` — P(stable/beta) · 官方稳定版灰色 Update 打开厂商安装器 · Beta 可检测，稳定版可作为回落 · 2026-11-22
- [x] [**Mattermost Desktop**](Mattermost-Desktop.md) · `Mattermost.Desktop` — G(stable) P(RC/nightly) · 一键 ZIP ✓（含旧 ID 迁移、RC/日期 nightly）· stable 结构化日志 ✓；RC/nightly 无独立说明 · 2026-11-16
- [x] [**Claude Desktop**](com-anthropic-claudefordesktop.md) · `com.anthropic.claudefordesktop` — P(stable/latest) C · 共享 bundle ID，读取 Claude 设置 · 两轨官方 ZIP · 2026-11-18
- [x] [**Chrome**](com-google-Chrome.md) · `com.google.Chrome` — P(stable/beta/dev/canary) · 4 channels, independent bundle IDs · 审计 2026-06-04 ✓
- [x] [**Firefox**](org-mozilla-firefox.md) · `org.mozilla.firefox` — P(stable/beta/esr/nightly/dev-edition) C(stable/beta/esr/nightly/dev-edition) · 5 channels · RemotingName 检测（修复 beta/esr 误判）· 5 个真实 bundle 验证 ✓ · 2026-06-04
- [x] [**Thunderbird**](org-mozilla-thunderbird.md) · `org.mozilla.thunderbird` — P(stable/beta/esr/nightly) C(stable/beta/esr) · 4 channels · RemotingName 检测（修复 beta bundle id + esr 跨 channel 误推）· 4 个真实 bundle 验证 ✓ · 2026-06-04
- [x] [**Edge**](com-microsoft-edgemac.md) · `com.microsoft.edgemac` — P(stable/beta/dev) · 3 channels, independent bundle IDs · **全 channel 一键 ✓**（beta/dev 一键接入 2026-07-03，pkg 取 enterprise API `Artifacts[].Location`，Team UBF8T346G9）· **三 channel 真实 bundle 验证 ✓**（pkg 展开取 app）· 版本方案核对通过 · 2026-06-04
- [x] [**Discord**](com-hnc-Discord.md) · `com.hnc.Discord` — P(stable/ptb/canary) · 3 channels, independent bundle IDs · **三 channel 官方 dmg 验证 ✓** · 2026-06-04
- [x] [**微信开发者工具**](com-tencent-wechatdevtools.md) · `com.tencent.wechatdevtools`（登记 id，磁盘上 2.02 是 `com.github.Electron`）— P(stable/rc/nightly) C · 3 channels · 真身份读 app 自带 `package.json`（`versionType`）· 一键 pkg ✓ · **三个渠道真实 pkg + 已装 2.01 全部 channel-verify ✓** · 2026-08-18
- [x] [**Warp**](dev-warp-Warp-Stable.md) · `dev.warp.Warp-Stable` — P(stable/preview/dev) C · 3 active channels, beta/canary 轨道废弃 · stable 一键 ✓ · **stable(scan)+preview+dev(dmg) 验证 ✓** · 2026-06-04
- [x] [**OrbStack**](dev-kdrag0n-MacVirt.md) · `dev.kdrag0n.MacVirt` — P(stable/beta/canary) C B · 3 channels, shared ID + ChannelBinding · 全 channel 一键 ✓ · **stable/beta/canary 三 channel 本机验证 ✓**（beta/canary 经 `updates_optinChannel` 取值验证，改动已还原）· 2026-06-04
- [x] [**Signal**](org-whispersystems-signal-desktop.md) · `org.whispersystems.signal-desktop` — P(stable/beta) · 2 channels, independent bundle IDs · **两 channel 官方 zip 验证 ✓** · 2026-06-04
- [x] [**Element**](im-riot-app.md) · `im.riot.app` — P(stable/nightly) · 2 channels, independent bundle IDs · **两 channel 验证 ✓ + 修复已发布 bug**（nightly id `io.element.nightly`→`im.riot.nightly`）· 2026-06-04
- [x] [**HBuilderX**](io-dcloud-HBuilderX.md) · `io.dcloud.HBuilderX` — P(stable/alpha) C · 2 channels, independent bundle IDs（alpha=`io.dcloud.HBuilderXAlpha`）· **全 channel 一键 ✓**（stable 一键接入 2026-07-03：版本源改 DCloud `release.json` + arm64 dmg，Team YQM5H857L5；alpha 早有一键）· **两 channel 本机验证 ✓**（stable channel-verify 复验 UPDATE 5.07→5.14）· 2026-06-04
- [x] [**Zed**](dev-zed-Zed.md) · `dev.zed.Zed` — G(stable+preview) C(stable+preview) · **两 channel 均经 GitHub 检测 ✓**（收尾补 stable rule 填上原缺口 + 修 Preview channel-gate 回归；`--check dev.zed.Zed-Preview` 全链 winning=GitHub/up-to-date）· 2026-06-04
- [x] [**Mullvad Browser**](net-mullvad-mullvadbrowser.md) · `net.mullvad.mullvadbrowser` — G(stable+alpha，两轨一键 universal dmg) · 2 channels, independent bundle IDs（alpha=`net.mullvad.mullvadbrowseralpha`）· 真包 15.0.24/15.0.25/16.0a13/12.0.4 验证 ✓ · 一键端到端待跑 · changelog 结构化但分节被压平 · 2026-10-16
- [x] [**Vorssaint**](com-vorssaint-utils.md) · `com.vorssaint.utils` — G(stable+beta，**两轨一键 dmg**) · 共享 bundle id **和 app 名**，beta 由真实版本后缀 `-beta.N` 分流 · cask `auto_updates true`，原通用 Homebrew 源会跳过 · beta 轨已在 `ChannelProofRegistry` 登记 artifact proof · **beta 端到端验过**：装 3.3.3-beta.1 → 收到 3.3.3-beta.3（不是 stable 3.3.2）→ 一键装绿 ✓ · 原「严格签名验证失败」结论复测未复现（没签名的是 dmg 容器，闸开在 .app 上）· 2026-09-03
- [x] [**Tailscale**](io-tailscale-ipn-macsys.md) · `io.tailscale.ipn.macsys` — P(stable) C · stable 一键 ✓ · unstable 未覆盖 · **stable 本机验证 ✓** · 2026-06-04
- [x] [**Fork**](com-DanPristupov-Fork.md) · `com.DanPristupov.Fork` — B(stable/beta) C · 2 channels, shared ID + feed-swap ChannelBinding · **beta（Fork 默认 Developer 渠道）+ stable 两 channel 真机验证 ✓**（stable 经 `applicationUpdateChannel=2` 验证，改动已还原）· 2026-06-04
- [x] [**Surge**](com-nssurge-surge-mac.md) · `com.nssurge.surge-mac` — B(stable/beta) · 2 channels, shared ID + feed-swap ChannelBinding · **beta（IncludeBetaBuilds=true）+ stable 两 channel 真机验证 ✓**（stable 经逐字节备份/还原验证，无需退出进程）· 2026-06-04
- [x] [**TablePlus**](com-tinyapp-tableplus.md) · `com.tinyapp.TablePlus` — B(stable/beta) C · 2 channels, shared ID + header-keyed ChannelBinding · **beta（IsReceiveBetaBuild=1）+ stable 两 channel 真机验证 ✓ + header 翻 710↔711 实证**（stable 经嵌套 pref 取值验证，改动已还原）· 2026-06-04
- [x] [**DuoPaste**](io-duopaste-daemon.md) · `io.duopaste.daemon` — B(stable/beta) · 2 channels, shared ID + channel-tag ChannelBinding · **beta + stable 两 channel 真机验证 ✓**（beta 用 `…-beta` 构建；stable 经 `sparkleIncludePrereleases` 取值验证，改动已还原）· 2026-06-04
- [x] [**CleanShot X**](pl-maketheweb-cleanshotx.md) · `pl.maketheweb.cleanshotx` — C B(license feed) · license-keyed Sparkle feed · **stable 本机验证 ✓**（2026-06-04：legit feed 最新条目与观测版本一致）· 2026-06-04
- [x] [**CapCut**](com-lemon-lvoverseas.md) · `com.lemon.lvoverseas` — P(stable/beta) B · 2 channels, shared ID + ChannelBinding（`joinBeta` 在容器外的 INI）· **全 channel 一键 ✓**（Team 22MMUN2RN5，两轨真实 dmg 挂载核对）· **两轨版本字段是反的**（beta 的 short=`9.3.4531` / version=`9.4.0-beta4`，故 beta `versionIsBuild:true`）· 同 id 有 MAS 副本（19.2.0），靠 `_MASReceipt` 分流 · 2026-08-27
- [x] [**Termius**](com-termius-dmg-mac.md) · 三个独立 bundle id：`com.termius.mac`（MAS，`MacAppStoreSource` 通用覆盖，无 registry）/ `com.termius-dmg.mac`（官网 dmg，P stable，既有）/ `com.termius-beta.mac`（P beta，本次新增）— **全 channel 一键 ✓**（beta 用 universal dmg，Team 6KN952WR85）· stable 既有 recipe 的 arm64-only 一键是刻意的 arm64-pin（DuoUpdater 自身 arm64-only），不是 bug；`changelogURL` 404 已由 `34dea5eb` 同日修好（改指 `docs.termius.com/changelog`，2026-09-14 复测 200）· issue #91、#102 · 2026-08-27
- [x] [**即时设计**](js-design.md) · `js.design` — P+B（正式版与 Beta 分轨，Apple 芯片和 Universal DMG） · 2026-12-12
- [x] [**Clash Mi**](com-nebula-clashmi.md) · `com.nebula.clashmi` — G C · 正式与预览版，四段版本、分轨历史及 universal DMG · 2026-12-12
- [x] [**v2rayN**](2dust-v2rayN.md) · `2dust.v2rayN` — G C · 正式与预览版，分轨检测和日志，DMG 内应用严格验签失败，仅检测 · 2026-12-12
- [x] [**UTM**](com-utmapp-UTM.md) · `com.utmapp.UTM` — G(stable+beta，一键) C + MAS/TestFlight 通用托管 · 包内无 channel 标记；用观测版本的 exact GitHub release `prerelease` 位判轨（判"这份拷贝是什么"），候选则按 `max(装机大版本线, 最新正式版)` 取 —— **UTM 的预览是每条线的前半段、会转正，不是平行轨** · 双渠道 changelog 隔离，beta 侧含转正条目 · 真实 v5.0.5 DMG 签名/公证验证 ✓ · 2026-09-03
- [x] [**Mac Mouse Fix**](com-nuebling-mac-mouse-fix.md) · `com.nuebling.mac-mouse-fix` — B(stable/beta) · 2 channels, shared ID + feed-swap ChannelBinding · **stable 端到端本机验证 ✓**（`channel-verify --check` 走生产 AppScanner→ChannelBinding→Sparkle，实时命中 stable feed，判定 up to date）· beta 侧 resolver 映射与真实 preview bundle 已核对，未在本机翻转该 app 自身的偏好文件 · 2026-09-12
- [x] [**VimR**](com-qvacua-VimR.md) · `com.qvacua.VimR` — B(stable/snapshot) C · Sparkle 2 但**没有 `SUFeedURL`**，feed 由代码按 `UserDefaults["168"]["use-snapshot-update-channel"]` 在 `appcast.xml` / `appcast_snapshot.xml` 间切换 → feed-swap ChannelBinding（snapshot = `.preview`）· 真包 0.67.0/0.66.1/snapshot 20250715/0.34.0/0.9.0 同 id 同 Team 核对 ✓ · `channel-verify` stable 两包 ✓，snapshot 经临时偏好验证 ✓ · 一键（EdDSA + Team 闸，tar.bz2）端到端 ✓（2026-11-11，本机 0.66.1→0.67.0，未运行一轮） · changelog 走 GitHub releases（`tagPattern` 排除 `neovim-v…`/`snapshot/…`），厂商不写分节标题 · 2026-11-11
- [x] [**HyperFrames**](dev-hyperframes-desktop.md) · `dev.hyperframes.desktop` — P(stable/canary) C(stable/canary) · 2 channels, independent bundle IDs · 版本只在 `HFBuildLabel`（两个版本键恒为 `0.1.0`），vendor 命名空间比较 · **两 channel 一键 zip + sha256 ✓**（真实拷贝 b270→b271、Canary b271→b272）· npm CLI 走通用 npm provider · 2026-10-06
- [ ] [**AFFiNE**](pro-affine-app.md) · `pro.affine.app` — G(stable+beta+canary，三轨一键 arm64 dmg) · 3 channels, independent bundle IDs（beta=`pro.affine.beta`、canary=`pro.affine.canary`）· 真包 0.27.3/0.27.4、0.27.5-beta.0/.1、2026.10.23/25 canary channel-verify ✓ · 0.5.x 预览版 `com.electron.affine` 经 `BundleIDMigration` 按 stable 检测（rewrite，一键先确认） · 一键端到端 stable ✓（2026-10-26，未运行/运行中两轮；beta/canary 只做过 channel-verify，没在真机上跑） · changelog: stable 结构化（分节保留），beta/canary 厂商不写说明 · 2026-10-26

## Microsoft Office family

> Word/Excel are installed via **MAS** → resolve via App Store (receipt wins the
> chain before VendorProbe). So the `versionIsBuild` VendorProbe path is NOT
> exercised by a MAS install and stays **needs-verify** for a non-MAS Office.
> PowerPoint/Outlook/OneDrive/Teams = `.pkg` casks → skipped (need sudo).

- [~] **Word** · `com.microsoft.Word` — P(stable, versionIsBuild, one-click) · ✓ install detected via **App Store** (VendorProbe path needs-verify) · C(regex，Office for Mac release notes 里 Word 段 + Office Suite 段；条目为 CFBundleShortVersionString `16.113.4`，探针比较 CFBundleVersion `16.113.26100421`，有意不匹配：运行中圆点不亮、`Changelog.carries` 为 false、verify 检查不触发；MAS 拷贝不用 recipe) · 2026-10-10
- [~] **Excel** · `com.microsoft.Excel` — P(stable, versionIsBuild, one-click) · ✓ install detected via **App Store** (VendorProbe path needs-verify) · C(regex，同页 Excel 段 + Office Suite 段，版本有意不匹配，同上) · 2026-10-10
- [ ] **PowerPoint** · `com.microsoft.Powerpoint` — P(stable, versionIsBuild, one-click) · ⏭ pkg/sudo · C(regex，同页 PowerPoint 段 + Office Suite 段，版本有意不匹配，同 Word) · 2026-10-10
- [ ] **Outlook** · `com.microsoft.Outlook` — P(stable, versionIsBuild, one-click) · ⏭ pkg/sudo · C(regex，同页 Outlook 段 + Office Suite 段，版本有意不匹配，见 [历史](com-microsoft-Outlook.md)) · 2026-10-10
- [ ] **OneDrive** · `com.microsoft.OneDrive` — P(stable, one-click) · ⏭ pkg/sudo · 探针读 standalone updater 的 Production manifest（`g.live.com/0USSDMC_W5T/MacODSUProduction`），一键取其 `UniversalPkgBinaryURL`（UBF8T346G9）· C(regex，learn.microsoft.com `sharepoint/sync-release-notes` 的 macOS Production Ring；条目取前三段版本，同探针) · 见 [历史](com-microsoft-OneDrive.md) · 2026-10-10
- [ ] **Teams** · `com.microsoft.teams2` — P(stable, one-click) · ⏭ pkg/sudo

## Single-channel — VendorProbe + optional Changelog

- [x] [**幕布**](com-mubu-desktop.md) · `com.mubu.desktop` — P · Desktop version API and arm64 DMG · 2026-12-14
- [x] [**CAD 快速看图**](com-glodonyuntu-cadreadermac.md) · `com.glodonyuntu.cadreadermac` — P+C · Four-part builds, universal DMG and grouped notes · 2026-12-14

- [x] [**语雀**](com-yuque-app.md) · `com.yuque.app` — P · 官网正式版通用 DMG，排除旧系统下载链接 · 2026-12-12
- [x] [**中国移动云盘**](com-cmic-mcloudformacosv2.md) · `com.cmic.mcloudForMacOSV2` — P · 官网 Mac 下载页的 Apple 芯片版 DMG · 2026-12-12

- [x] [**闪念贝壳 (ideaShell for China)**](com-rrd-ideashell.md) · `com.rrd.ideashell` — P · China release feed and arm64 ZIP · 2026-12-14
- [x] [**SimpleMind Pro**](com-modelmakertools-simplemindosx.md) · `com.modelmakertools.simplemindosx` — P+C · 官网正式版构建号检测、公证 DMG 与结构化日志 · 2026-12-10

- [x] [**Apipost 8**](com-apipost-apipost-fe-desctop-cn-8-x.md) · 官网 Apple 芯片版检测、DMG 和分组日志 · 2026-12-12
- [x] [**uTools**](org-yuanli-utools.md) · 官网 Apple 芯片版检测、DMG 和结构化日志 · 2026-12-12
- [x] [**网易叭哥说**](com-bageshuo.md) · `com.bageshuo` — P C，官网正式版检测、签名更新归档与 Mac 逐版日志。
- [x] [**SmartGit**](com-syntevo-smartgit.md) · `com.syntevo.smartgit` — P C，26.2 同系列正式补丁，官网含 Git 的 ARM64 副本可一键。
- [x] [**OnyX**](com-titanium-OnyX.md) · `com.titanium.OnyX` — P C，官网正式包按 macOS 大版本分流，当前系统系列有结构化日志。

- [x] [**Foxmail for Mac（官网版）**](com-tencent-Foxmail.md) · `com.tencent.Foxmail` — P+C · 官网构建号检测、签名 DMG 一键升级与结构化日志 · 2026-12-08
- [x] [**腾讯视频**](com-tencent-tenvideo.md) · 官网 DMG、构建号检测和当前版日志 · 2026-12-08
- [x] [**喜马拉雅**](com-gemd-iting.md) · `com.gemd.iting` — P · 官网 Mac 客户端检测与 Universal DMG · 2026-12-12
- [x] [**汽水音乐**](com-soda-music.md) · 官网 Apple 芯片版检测和 DMG · 2026-12-08
- [x] [**爱奇艺**](com-iqiyi-player.md) · 官网 DMG 和当前版日志 · 2026-12-08
- [x] [**芒果 TV**](com-mgtv-pcclientx.md) · 官网 Mac 下载版检测和 DMG · 2026-12-08
- [x] [**淘宝桌面版**](com-taobao-desktop.md) · 官网 Apple 芯片版检测和 DMG · 2026-12-08
- [x] [**360 极速浏览器 Pro**](net-qihoo-360browser.md) · 官网 16.x 版本检测，安装打开官网下载页 · 2026-12-08
- [x] [**TRAE CN**](cn-trae-app.md) · 官网正式版 DMG 和结构化日志 · 2026-12-08
- [x] [**CodeBuddy CN**](com-tencent-codebuddycn.md) · 官网构建号检测、签名 ZIP 和结构化日志 · 2026-12-08
- [x] [**FinalShell**](st.md) · 官网 PKG 元数据检测和历史日志，安装由用户处理 · 2026-12-08
- [x] [**PixPin**](com-depthpicture-PixPin.md) · 官网正式版与 Beta 各自更新及日志 · 2026-12-08
- [x] [**爱思助手**](cn-i4Tools-mac.md) · `cn.i4Tools.mac` — P · 官网 Apple 芯片版版本检测，安装由用户处理 · 2026-12-07
- [x] [**同花顺 Mac 版**](cn-com-10jqka-macstock.md) · `cn.com.10jqka.macstock` — P · 官网重定向与完整 DMG · 2026-12-12
- [x] [**千问**](com-alibaba-tongyi.md) · `com.alibaba.tongyi` — P · 官网 universal DMG 与构建号检测 · 2026-12-07
- [x] [**哔哩哔哩**](com-bilibili-bilibilipc.md) · `com.bilibili.bilibiliPC` — P+C · 官网 universal DMG 校验清单 SHA-512，解析当前版说明 · 2026-12-07
- [x] [**腾讯元宝**](com-tencent-yuanbao.md) · `com.tencent.yuanbao` — P · 官网 universal DMG 与三段产品版本检测 · 2026-12-07
- [x] [**阿里云盘**](com-alicloud-smartdrive.md) · `com.alicloud.smartdrive` — P · 官网 Apple 芯片正式版检测与 DMG · 2026-12-07
- [x] [**123 云盘**](com-mac123-mfy.md) · `com.mac123.mfy` — P · 官网 arm64 检测和 DMG 更新 · 2026-12-12
- [x] [**天翼云盘**](21cn-cloud-dist.md) · `21cn.cloud.dist` — P+C · 官网 Intel 包检测和日志 · 2026-12-12
- [x] [**贝锐蒲公英**](com-oray-pgy-visitorent.md) · `com.oray.pgy.visitorent` — P+C+B · 官网稳定版和 Beta 分轨检测及日志 · 2026-12-12
- [x] [**钉钉**](com-alibaba-DingTalkMac.md) · `com.alibaba.DingTalkMac` — P+C · 官网正式版检测、签名 PKG 与 Mac 逐版日志 · 2026-12-07
- [x] [**抖音**](com-bytedance-douyin-desktop.md) · `com.bytedance.douyin.desktop` — P · 官网正式版检测与 DMG · 2026-12-07
- [x] [**剪映专业版**](com-lemon-lvpro.md) · `com.lemon.lvpro` — P+C · 官网正式版检测、DMG 与日志 · 2026-12-07
- [x] [**企业微信**](com-tencent-WeWorkMac.md) · `com.tencent.WeWorkMac` — P+C · 官网正式版检测、DMG 与日志 · 2026-12-07
- [x] [**腾讯会议**](com-tencent-meeting.md) · `com.tencent.meeting` — P+C · 官网正式版检测、DMG 与日志 · 2026-12-07
- [x] [**QQ**](com-tencent-qq.md) · `com.tencent.qq` — P+C · 官网正式版检测、DMG 与日志 · 2026-12-07
- [x] [**豆包（Doubao）**](com-bot-pc-doubao.md) · `com.bot.pc.doubao` — P+C · 官网正式版 Apple Silicon DMG 与最新版本说明 · 2026-12-07
- [ ] [**网易云音乐**](com-netease-163music.md) · `com.netease.163music` — P+C · 官网 ARM64 正式版 DMG，结构化历史日志覆盖至 3.1.8 · 2026-12-07

- [~] [**WPS Office（中国官网版）**](com-kingsoft-wpsoffice-mac.md) · `com.kingsoft.wpsoffice.mac` — P · 官网正式版 arm64 DMG · 逐版日志需登录金山文档 · 2026-12-07
- [x] [**飞书（Feishu）**](com-electron-lark.md) · `com.electron.lark` — P · 官网 Apple Silicon 正式版 DMG，按签名框架清单对比产品版本 · 2026-12-07
- [x] [**CursorSense**](jp-plentycom-CursorSense-app.md) · `jp.plentycom.CursorSense.app` — P+C · 官网正式版 DMG 与逐版日志 · 2026-12-03
- [x] [**Inkdrop**](info-pkpk-inkdrop.md) · `info.pkpk.inkdrop` — P+C · 官网正式版 ARM ZIP 与桌面版公告 · 2026-12-03
- [x] [**Keyboard Maestro**](com-stairways-keyboardmaestro-editor.md) · `com.stairways.keyboardmaestro.editor` — P+C · 同付费大版本检测与日志 · 2026-12-03
- [x] [**Tunnelblick**](net-tunnelblick-tunnelblick.md) · `net.tunnelblick.tunnelblick` — P+C · 官网稳定及测试版检测与逐版日志，厂商负责安装 · 2026-12-03
- [x] [**OmniDiskSweeper**](com-omnigroup-OmniDiskSweeper.md) · `com.omnigroup.OmniDiskSweeper` — P+C · 官网正式及公开测试版检测、签名归档和逐版日志 · 2026-12-05

- [x] [**Seafile Client**](com-seafile-seafile-client.md) · `com.seafile.seafile-client` — P+C · 官网 Mac 同步客户端版本化 DMG 与 Wiki 日志 · 2026-12-03
- [x] [**SteerMouse**](jp-plentycom-app-SteerMouse.md) · `jp.plentycom.app.SteerMouse` — P+C · 官网正式版 DMG 与更新历史 · 2026-12-03
- [x] [**Time Out**](com-dejal-timeout.md) · `com.dejal.timeout` — P+C · 官网正式版按 macOS 兼容性选择 ZIP 与分节日志 · 2026-12-03
- [x] [**Free Download Manager**](org-freedownloadmanager-fdm6.md) · `org.freedownloadmanager.fdm6` — P+C · 官网 ARM 正式版 DMG 与结构化日志 · 2026-12-03

- [x] [**夸克网盘**](com-quark-clouddrive-desktop.md) · `com.quark.clouddrive.desktop` — P · 官网新版 stable 用 arm64 完整 DMG · Homebrew 副本沿用 Brew · 旧 Electron 版 feed 跳回官网 · 2026-12-01
- [x] [**夸克浏览器**](com-quark-desktop.md) · `com.quark.desktop` — P · 官网 stable 用 arm64 完整 DMG · 2026-12-04

- [x] [**Integrity**](com-peacockmedia-integrity.md) · `com.peacockmedia.integrity` — P+C · 官网免费版正式 DMG 与结构化发布记录 · 2026-11-29

- [x] [**RawTherapee**](com-rawtherapee-rawtherapee5.md) · `com.rawtherapee.RawTherapee`、`com.rawtherapee.rawtherapee5` — P+C · 两代官网正式版按 macOS 兼容范围检测，版本化结构日志 · 一键缺口为 ZIP 内套 DMG 与 bundle ID 迁移 · 2026-11-28

- [x] [**Dataflare**](app-dataflare-desktop.md) · `app.dataflare.desktop` — P+C · 官方正式版更新接口、版本化 arm64 DMG 和 Markdown 日志 · 2026-11-28
- [x] [**LICEcap**](com-cockos-LICEcap.md) · `com.cockos.LICEcap` — P+C · Cockos 官网正式版 DMG 和保留平台标记的历史日志 · 2026-11-28
- [x] [**Sigil**](com-sigil-ebook-Sigil-app.md) · `com.sigil-ebook.Sigil.app` — P+C · 官网 arm64 TXZ 和分版本的官方发布记录 · 2026-11-28

- [x] [**OpenCode (Rune)**](anomaly-opencode-rune.md) · `anomaly.opencode-rune` — P+C · 官方 dev 轨，arm64 DMG 和 SHA-256 · 2026-11-28

- [x] [**Mixxx**](org-mixxx-mixxx.md) · `org.mixxx.mixxx` — P+C · 官网 ARM 正式版 DMG 和手册结构化日志 · 2026-11-28

- [x] [**GitButler**](com-gitbutler-app.md) · `com.gitbutler.app` — P+C · 官网 ARM64 正式轨与版本化 tar.gz · 本机 0.23.4 → 0.23.5 一键和结构化日志通过 · 2026-11-28
- [x] [**Kodi**](org-xbmc-kodi.md) · `org.xbmc.kodi` — P+C · 官网 ARM64 正式版 DMG 和 RSS 日志 · 本机 21.2 → 21.3 一键和结构化日志通过 · 2026-11-28
- [x] [**PPSSPP**](org-ppsspp-ppsspp.md) · `org.ppsspp.ppsspp` — P+C · 官网免费正式版 DMG 和结构化日志 · 本机 1.20.3 → 1.20.4 一键和结构化日志通过 · 2026-11-28
- [x] [**TaskPaper**](com-hogbaysoftware-TaskPaper3-direct.md) · `com.hogbaysoftware.TaskPaper3.direct` — P+C · 官网正式版 DMG 与发布记录 · 本机 3.9.3 → 3.9.4 一键和结构化日志通过 · 2026-11-28

- [x] [**Backblaze Computer Backup**](com-backblaze-Backblaze.md) · `com.backblaze.Backblaze` — P · 验证版本化 DMG 后以灰色 Update 打开厂商安装器 · 2026-11-22
- [x] [**小麥注音 McBopomofo**](org-openvanilla-inputmethod-McBopomofo.md) · `org.openvanilla.inputmethod.McBopomofo` — P · 用户级副本以灰色 Update 打开官方安装器 · 2026-11-22
- [x] [**BlockBlock**](com-objective-see-blockblock-helper.md) · `com.objective-see.blockblock.helper` — P · 官网 ZIP 摘要校验后从灰色 Update 打开厂商安装器 · 2026-11-22
> ✓ marks = on-machine verified 2026-06-04 via `channel-verify` against a real
> installed bundle (full production chain). The sweep's raw output is an
> installed-app inventory, so it stays local (`application-test/records/`,
> gitignored) — per-app conclusions live in each app's audit instead.

- [x] [**Suspicious Package**](com-mothersruin-SuspiciousPackageApp.md) · `com.mothersruin.SuspiciousPackageApp` — P+C · 4.7→4.8 一键 DMG ✓（停用/运行中）· 结构化发布历史 ✓ · 2026-11-16
- [x] [**MasterGo**](com-master-electron.md) · `com.master.electron` — P（Apple 芯片版 DMG，SHA-512） · 2026-12-12
- [x] [**妙多 / Motiff**](com-Kanyun-Motiff.md) · `com.Kanyun.Motiff` / `com.Motiff.MotiffEng` — P C（分区更新，当前版日志） · 2026-12-12
- [x] **VS Code** · `com.microsoft.VSCode` — P C (one-click) · ✓ src=Vendor
- [x] [**super.engineering**](com-zarifpour-superconductor.md) · `com.zarifpour.superconductor` — P C B (one-click) · ✓ src=Vendor · 版本是 commit hash，按 `changelog.json` 的发布顺序比较 · 审计 2026-09-11
- [x] [**MuMu 模拟器 Pro**](com-netease-mumu-nemux.md) · `com.netease.mumu.nemux` — P+C（国内 Apple 芯片版） · 2026-12-12
- [x] **Codex → ChatGPT** · `com.openai.codex` — P C (one-click) · ✓ src=Vendor · 独立 Codex 桌面端 2026-07 并入 ChatGPT app（cask `codex-app` 已 `deprecate! … replacement_cask: "chatgpt"`），**bundle id 未变**——真包核实 ChatGPT.app 仍登记 `com.openai.codex` / `26.825.51511`，既有 recipe 全链 ✓（2026-08-30 复验）
- [x] [**必剪**](com-bilibili-bcutcreator.md) · `com.bilibili.bcutcreator` — P C（Apple 芯片版 DMG） · 2026-12-12
- [x] [**摹客经典版**](com-mockplus-desktop-chinese.md) · `com.mockplus.desktop.chinese` — P C（官网手动下载） · 2026-12-12
- [x] **Cursor** · `com.todesktop.230313mzl4w4u92` — P · ✓ src=Vendor
- [x] [**Notion**](notion-id.md) · `notion.id` — P C · ✓ src=Vendor · **三个产物版本互不同步**（官网 307 universal / `latest-mac.yml` 纯 x64 / `arm64-mac.yml` 是独立轨）· `arm64-mac.yml` 不是另一个架构而是 `channel: arm64` 的另一条轨，故 ElectronManifestSource 不应接管 · 2026-09-01
- [x] **Obsidian** · `md.obsidian` — P C · ✓ src=Vendor
- [x] [**Figma**](com-figma-Desktop.md) · `com.figma.Desktop` (+beta `com.figma.DesktopBeta`) — P(stable/beta) C (one-click) · 2 独立 bundle, Pattern A · 真机验证 2026-06-06 ✓
- [x] **Slack** · `com.tinyspeck.slackmacgap` — P C · ✓ src=Vendor
- [x] **1Password** · `com.1password.1password` — P C · ✓ src=Vendor
- [x] **Sublime Text** · `com.sublimetext.4` — P C · ✓ src=Vendor
- [x] **Sublime Merge** · `com.sublimemerge` — P · ✓ src=Vendor
- [x] **LM Studio** · `ai.elementlabs.lmstudio` — P C · ✓ src=Vendor
- [x] **ChatWise** · `app.chatwise` — P C · ✓ src=Vendor
- [x] **Conductor** · `com.conductor.app` — P C · ✓ src=Vendor
- [x] **Postman** · `com.postmanlabs.mac` — P C (one-click) · ✓ src=Vendor
- [x] **AweSun** · `com.oray.sunlogin.macclient` — P C (one-click, WAF) · ✓ src=Vendor
- [x] [**VLC**](org-videolan-vlc.md) · `org.videolan.vlc` — P C (one-click, two-stage changelog) · ✓ src=Vendor · nightly 共享 bundle id，未签名 → **一键永久不可**，检测已可行（#93 已解决），尚未接 recipe（issue #95）
- [x] [**Docker**](com-docker-docker.md) · `com.docker.docker` — P C (one-click dmg) · ✓ src=Vendor · 外层 backend 拥有更新流程；嵌套 GUI 的 Squirrel 是闲置框架，不借给扫描器 · 2026-09-02
- [x] **Raycast** · `com.raycast.macos` — P · ✓ src=Vendor
- [x] [**Raycast Agents**](com-raycast-agents.md) · `com.raycast.agents` — P C (one-click DMG) · ✓ src=Vendor
- [x] **Alfred** · `com.runningwithcrayons.Alfred` — P · ✓ src=Vendor
- [x] **Shottr** · `cc.ffitch.shottr` — P · ✓ src=Vendor
- [x] **The Unarchiver** · `com.macpaw.site.theunarchiver` — P · ✓ src=Vendor
- [x] [**腾讯柠檬清理完整版**](com-tencent-Lemon.md) · `com.tencent.Lemon` — P C · 官方 DMG 与版本日志 · 2026-12-12
- [x] [**腾讯新闻**](com-tencent-macNet.md) · `com.tencent.macNet` — P · Stable Apple Silicon ZIP with SHA-512 verification · 2026-12-14
- [x] [**CleanMyMac 5**](com-macpaw-CleanMyMac5.md) · `com.macpaw.CleanMyMac5` — P C (one-click zip) · ✓ src=Vendor · **厂商自己的 Sparkle 主机**（`updates.cleanmymac.com`；devmate 那份停在 5.3.1，不能用）· 一键 5.7.2 → 5.7.3 真机 ✓（未运行 / 运行中两轮）· changelog 结构化 ✓（what's-new 页，`<li>` 优先、`<p>` 兜底）· 2026-11-01
- [x] [**Gemini 2**](com-macpaw-site-Gemini2.md) · `com.macpaw.site.Gemini2` — P (one-click zip, versionIsBuild) · ✓ src=Vendor · DevMate feed，最新一条把 build 写进 `sparkle:shortVersionString`（407）而包内是 2.10.2 → 比 build（406 → 407）· 一键 2.10.1 → 2.10.2 真机 ✓（未运行 / 运行中两轮）· changelog 无法结构化（acknowledged）· 2026-11-01
- [x] [**Trim Enabler**](org-cindori-TrimEnabler4.md) · `org.cindori.TrimEnabler4` — P (one-click zip) · ✓ src=Vendor · DevMate feed，产品冻结在 4.3.6，x86_64 only · changelog 网页（无法结构化）· 2026-10-12
- [x] **Orion** · `com.kagi.kagimacOS` — P · ✓ src=Vendor
- [x] [**Dropbox**](com-getdropbox-dropbox.md) · `com.getdropbox.dropbox` — P (one-click dmg) · ✓ src=Vendor · **一键改取 `arch=arm64` 包**：不带参数的 dmg 是 x86_64-only，Apple silicon 上被架构闸拒 · 2026-09-14
- [x] **Plex** · `tv.plex.desktop` — P · ✓ src=Vendor
- [x] **ImageOptim** · `net.pornel.ImageOptim` — P · ✓ src=Sparkle
- [x] [**LibreWolf**](net-librewolf-librewolf.md) · `net.librewolf.librewolf` — P · ✓ **修复 bundle id + 端点(GitLab→Codeberg)** · **detection-only（不可一键）**：dmg ad-hoc 签名/无 Developer ID/未公证，过不了签名闸（2026-07-03 实测）
- [x] **MacUpdater** · `com.corecode.MacUpdater` — P C · ✓ src=Vendor (upstream discontinued)
- [x] **IntelliJ IDEA** · `com.jetbrains.intellij` — P C (EAP via Toolbox) · ✓ src=Toolbox(managed)
- [x] **JetBrains Toolbox** · `com.jetbrains.toolbox` — P C (one-click) · ✓ src=Vendor · **一键接入 2026-07-03**（macM1 dmg 取 releases API，Team 2ZEFAR8TH3）· channel-verify 复验 ✓
- [x] **Android Studio** · `com.google.android.studio` — P · ✓ src=Toolbox(managed)
- [x] [**WeChat (微信 官网版)**](com-tencent-xinWeChat.md) · `com.tencent.xinWeChat` — P C (one-click dmg) · ✓ src=Vendor · 检测=公开 Sparkle appcast 截 3 段 marketing（4.1.10.53→4.1.10，不比 build）· changelog=官网 per-version 页 sourceTemplate · live smoke=up to date · 2026-06-16
- [x] [**Wispr Flow**](com-electron-wispr-flow.md) · `com.electron.wispr-flow` — P (one-click zip via `.versionTemplate`) · real DMG + live probe ✓ · 2026-08-17
- [x] [**Granola**](com-granola-app.md) · `com.granola.app` — P（one-click universal dmg ✓ 端到端）· 无 changelog · old→new 真包验证 ✓ · 2026-10-08
- [x] [**Longbridge Desktop（长桥桌面版）**](com-longbridge-app-desktop.md) · `com.longbridge.app.desktop` — P+C (stable + preview, one-click arm64 dmg) · changelog 读英文逐版本页 · stable + preview real DMGs verified ✓（preview 不是退役轨：独立 bundle `…desktop.preview`，recipe 活着，2026-09-14 复测 `1.0.0-preview.1`）· 2026-08-25
- [x] [**Aside**](at-studio-AsideBrowser.md) · `at.studio.AsideBrowser` — P (detection-only) C · Chromium/Omaha 自更新,无 Sparkle · 版本读 `version_info.json` 的 mac 对象(按平台分轨) · changelog 读 `.md`、跨平台共用 · 真实 DMG 核对 ✓ · 2026-09-14
- [x] [**Muse**](com-meta-endo.md) · `com.meta.endo` — P (one-click, Sparkle 放行时) · Sparkle feed 被 facebook 登录墙（多数 302→/login），撞墙时由 Homebrew cask API 的版本号接手（只检测；`muse.ai` latest 链接 09-25 起需登录）· 真包 ✓ · 2026-09-25
- [x] [**Stremio**](com-westbridge-stremio5-mac.md) · `com.westbridge.stremio5-mac`（旧 id `com.stremio.stremio-shell-macos` 仅检测）— P (one-click arm64 dmg) · 外壳自己的 `updater/check`，比下载页新一版 · 无 changelog · v4（`com.smartcodeltd.stremio`）厂商已冻结，不接 · old→new 真包 channel-verify ✓ · 2026-10-16
- [x] [**GitKraken Desktop**](com-axosoft-gitkraken.md) · `com.axosoft.gitkraken` — P (one-click arm64 zip) C · Squirrel.Mac `release.gitkraken.com/darwin-arm64/RELEASES` · changelog 读 help 站 release notes（保留分类标题）· ⚠️ On-Premise Serverless edition 同 bundle id 同 Team，靠 asar 里的 `clientType.js` 区分，非 NORMAL 只检测不给一键（`OneClickGate`） · 12.5.0/12.6.0 真包 channel-verify ✓ · 2026-10-16
- [x] [**Kitten Preview**](dev-kitten-Kitten-Preview.md) · `dev.kitten.Kitten-Preview` — P (detection-only) C · Zed 式 release service `releases/preview/latest/asset` · ad-hoc 签名无 Team ID，一键不可行 · stable 轨未开放 · 2026-10-12
- [x] [**Snipaste**](com-Snipaste.md) · `com.Snipaste` — P C (one-click universal dmg via `.versionTemplate`) · 版本读官网 `versions` JSON 的 `mac_version`（cask 是 `auto_updates`）· changelog 读 docs 站的 `Changelog.md` · app 内 beta 开关未接（2.11.3 Free 界面不显示该开关） · 真包 old→new ✓ · 2026-10-16
- [x] [**Charles**](com-xk72-Charles.md) · `com.xk72.Charles` — P C (one-click universal dmg, `.versionTemplate`) · Java 应用无 Sparkle，读官网 latest-release 页的隐藏表单字段 · 版本与装机版本两边都锁 5.x（大版本付费升级）· 4.x 未接（dmg 带 SLA）· beta 轨现无构建 · 真包 channel-verify ✓ · 2026-10-16
- [x] [**Beyond Compare**](com-ScooterSoftware-BeyondCompare.md) · `com.ScooterSoftware.BeyondCompare` — P C (one-click, zip) · BC5 / BC4 共用 bundle id、跨代际付费，各一条 probe 锁代际 · 读官网下载页 · 2026-10-16
- [x] [**AirCard**](com-mak5er-aircard.md) · `com.mak5er.aircard` — G (detection-only) · ad-hoc 签名无 Team ID，一键过不了 Team 闸 · 2026-09-24
- [x] [**Comet**](ai-perplexity-comet.md) · `ai.perplexity.comet` — P · 一键 ✓（2026-08-29，`.fixed` 指向网关）· redirect version avoids stale rollout API · real DMG + live probe ✓ · 2026-08-17
- [x] [**Devin Desktop**](com-exafunction-windsurf.md) · `com.exafunction.windsurf` — P (one-click dmg via `.bodyPattern`) · former Windsurf bundle · real DMG + live probe ✓ · 2026-08-17
- [x] [**AionUi**](com-aionui-app.md) · `com.aionui.app` — P C · changelog=GitHub releases（2026-10-10）· 一键 ✓（2026-08-29，`.versionTemplate` + sha512 闸）· real DMG + live probe ✓ · 2026-08-17
- [x] [**Msty Studio**](MstyStudio.md) · `MstyStudio` — P · 一键 ✓（2026-08-29，arm64 条目的 sha512）· real DMG + live probe ✓ · 2026-08-17
- [x] [**Grok Bot**](com-anysphere-sand.md) · `com.anysphere.sand` — P (one-click arm64 dmg, Team DCNK4UB866) · xAI 的产品但由 Anysphere 构建，走 Cursor 的更新基建（`api2.cursor.sh` / `downloads.cursor.com`），接口上的 app name 是 `sand` · asar 里的 nightly/dogfood 两轨客户端与服务端都不可达，故单 channel · 官网按钮那条无版本号、cask livecheck 那条最新时回 204，都不用 · 真实 DMG + live probe ✓ · 2026-08-29
- [x] [**TimeMachineEditor**](com-tclementdev-timemachineeditor-application.md) · `com.tclementdev.timemachineeditor.application` — P (one-click pkg, Team 68GTH78H6S) · cask `auto_updates:true` 被跳过，故 vendor 主页是唯一版本源 · 无 JSON API，读首页下载链接文字里的版本号，与 Homebrew 自己的 livecheck 独立印证 · pkg 装了 LaunchDaemon，故一键必须走 `.pkg` 而非 dmg/zip · 真实 pkg 展开验证 + live probe ✓ · 2026-08-29
- [x] [**Mounty for NTFS**](com-cu4uc-mounty.md) · `com.cu4uc.mounty` — P (one-click universal dmg via `.versionTemplate`, Team SG6DU88C24) C · 无自更新器，版本与 changelog 都读官网单页的「Version History」（HTML 抓取）· brew 装的副本由 Homebrew 应答（cask 无 `auto_updates`）· 真包 1.1–2.4 七个 id/Team 一致 · channel-verify 2.3 → 2.4、2.4 up to date ✓ · changelog 结构化 21 条（无分节）· 一键真机待跑 · 2026-10-16

- [x] [**搜狗输入法 (SogouInput)**](com-sogou-inputmethod-sogou.md) · `com.sogou.inputmethod.sogou` — P · 版本读**厂商自己的条件更新接口**（pin `v=0.0.0.1` 装成很旧的客户端去问；已验证不做分段升级，六个历史版本都答同一个最新版）· 返回的版本与 `CFBundleShortVersionString` 四段完全一致，无需任何裁剪 · 哨兵 `1.0.0.1` 由 `update_pack_url` 守卫挡掉 · 不发设备 hash · notes 走更新日志页，由 ChangelogRecipe 渲染（页面 GBK；条目三段对安装版四段，有意接受）· **一键**：自更新包是裸 `Contents<版本>` 双层 zip（无 `.app`），由 `ContentsPayload` 装配后走 Contents 轮换；三个脚本都不跑（`pre.sh` 只在不可写时动、`post.sh` 是 2019 年那版的死代码、`switch.sh 1` 会删词库）· 2026-08-28 / 2026-09-20
- [x] [**豆包输入法 (DoubaoIme)**](com-bytedance-inputmethod-doubaoime.md) · `com.bytedance.inputmethod.doubaoime` — P+C · 比厂商 version code（装机侧在自定义键 `Wave Build Version Number`，CFBundleVersion 是废号 1）· changelog 走 app 自己的更新接口 · 一键 ✓（2026-08-28，走输入法 Contents 轮换而非整包覆盖）· channel-verify ✓ · 2026-08-21
- [x] [**千问输入法 (QianwenIME)**](com-qianwen-inputmethod-desktopime.md) · `com.qianwen.inputmethod.desktopime` — P · app 自己的更新检查是 Quark PUDS protobuf + WSG 加密，读不了，改读官网下载按钮读的那条 JSON · `ch=pcqwenime@homepage_official` 是关键参数，不认识的值静默回落到一个旧包 · 比包名里的四段号（= `CFBundleVersion`），显示前三段 · 官网 `api/download-config` 是坑（自相矛盾 + 官网自己不用）· 无 changelog 页 · **一键 ✓**（dmg → 安装器壳 → `nestedArchivePath` 取内层 zip，装法走输入法 Contents 轮换——厂商自更新 `update.sh` 正是 `renameatx_np` 换 `Contents`，只读安装器那份脚本会判反）· channel-verify + 真包闸链 + **真机红→绿 ✓**（外层 inode、输入源注册、用户数据全部保持；造红用厂商自己的 update.sh）· 2026-09-18
- [x] [**微信输入法 (WeType)**](com-tencent-inputmethod-wetype.md) · `com.tencent.inputmethod.wetype` — P+C · 读厂商安装器自己读的 InstallInfo manifest（此前抓的是**安装器壳的版本**，用错 namespace 不会失败、只会答错号）· **一键 ✓（2026-08-28 重新接入，Contents 轮换 + 用户数据快照）**——0.3.25 上线当天撤回的那条，证据链与复活理由都在文档里 · 真机红→绿 656→657 + 回滚实测 ✓（历史 payload 仍可取，用来造红）· 2026-08-28
- [x] [**百度输入法**](com-baidu-inputmethod-BaiduIM.md) · `com.baidu.inputmethod.BaiduIM` — P · 官网 ZIP 内层四段构建号 · 标准路径管理员授权轮换 Contents · 2027-01-01
- [x] [**讯飞输入法**](com-iflytek-inputmethod-iFlytekIME.md) · `com.iflytek.inputmethod.iFlytekIME` — P · 官网 Mac 版检测 · 2026-12-12

- [x] [**WorkBuddy（国内站）**](com-tencent-workbuddy-mac.md) · `com.tencent.workbuddy.mac`（5.3.14 及以前是 `com.workbuddy.workbuddy`，见 `BundleIDMigration`） — P (one-click) · 与国际站是两个独立 app，非 channel · 按架构分两条 recipe · 两站共用的端点/陷阱/一键闸写在这份 · 真实 DMG channel-verify ✓ · 2026-08-27
- [x] [**WorkBuddy AI（国际站）**](com-workbuddy-workbuddy-ai.md) · `com.workbuddy.workbuddy-ai` — P (one-click) · 按架构分两条 recipe · changelog 页滞后于自己的轨道（厂商侧）· 共用部分链到国内站那份 · 真实 DMG channel-verify ✓ · 2026-08-27
- [x] [**Cape**](so-cape-app.md) · `so.cape.app` — P+C · 官网版本检测、按原架构选择 SHA-256 校验的 ZIP、分组日志 · 2026-12-27
- [x] [**Canva**](com-canva-CanvaDesktop.md) · `com.canva.CanvaDesktop` — P (one-click, dmg + feed sha512) · Electron 套壳，端点取自 app 自带 `app-update.yml` · cask 是 `auto_updates` 且滞后一版 · beta 轨道 2024-11 起废弃，pattern 以数字点结尾拒读 · 真实 DMG + live probe + `duo check` 全链 ✓ · 2026-08-27
- [x] [**Little Snitch**](at-obdev-littlesnitch.md) · `at.obdev.littlesnitch` — P(stable/nightly) C(stable only) · 2 channels，共享 bundle id，channel 词烤进 `CFBundleShortVersionString`（`ReleaseChannel.detect()` 新增 0.7 步）· 端点是 Homebrew cask 自己 livecheck 也在用的 obdev 静态 feed，两 cask 均 `auto_updates` 故原本 `.unknown` · **detection-only**：网络防火墙 + System Extension，一键需要真机红→绿验证才能开 · 未装机审计，从官方 dmg 挂载验证 · 2026-08-29
- [x] [**Carbon Copy Cloner**](com-bombich-ccc.md) · `com.bombich.ccc` — P(CCC5/CCC6/CCC7 stable + CCC7 beta，均 detection-only) · **三个独立、仍可下载的大版本代际共用同一 bundle id**（真机核实），`?v=latest` 只给最新的 CCC7，跨代际比较会把 CCC5/6 用户导向一次付费大版本升级——修法是新增 `VendorProbeRecipe.installedVersionPattern`（`hostRequirement` 的对偶，锁定装机代际）+ `VendorProbeSource` 新增一道过滤，四条 recipe 各自独立 `variant` · 有 `SUFeedURL` 但两条(CCC7 自己的 + CCC5/6 共用的)都回空 body，Sparkle 静默失效；改读 `download_ccc.php?v=<ccc7|ccc6|ccc5>` 重定向文件名（cask livecheck 用的是 `?v=latest`，按代际限定才不会在 CCC 8 发布时跨代际）· cask 是 `auto_updates` · beta 用 `?v=latestbeta`（无连字符，2026-08-29 补齐）· channel 信号是版本串 `-b<N>` 短后缀，`ReleaseChannel.detect()` 新增 step 0.8 · changelog：四条按版本窗口分代际的 `ChangelogRecipe`（2026-10-10）· 2026-08-29
- [x] [**Windscribe**](com-windscribe-client.md) · `com.windscribe.client`（**不是 cask 写的 `com.windscribe.gui.macos`**）— P(stable/beta/guinea pig) C B · 3 channels，共享 bundle id + `ChannelBinding` · 渠道读的是被 **SimpleCrypt 加密**的 `engineSettings.updateChannel`——密钥是厂商开源仓库里的明文常量，字段排在流的第 4 位、在所有 version 分支之前（真实 plist 对齐，三个取值全验过；当场抓出 qChecksum 写成了 Qt4 版本，往返测试结构上抓不到）· 三轨是**成熟度阶梯**不是平行列车（官方文档 + feed 回放确认），所以 beta recipe 读 `beta:[01]`、gp 读 `[0-2]` 再 `selectHighest` 取 max · stable 走更小的 `ChangeLogs/summary` · 一键**结构性拒绝**（dmg 里只有安装器壳，安装要写 LaunchDaemon + 特权 helper + system extension）· changelog 三轨各一条（非 stable 带 `includesPromotedStable`，正是阶梯语义）——代价是 GitHub 分不出 beta 与 guinea pig，面板会多列另一轨和未公告的构建，已钉成断言 · 五份真实构建 + 真机全链验证 ✓ · 2026-09-07
- [x] [**MySQL Workbench**](com-oracle-mysqlworkbench.md) · `com.oracle.mysqlworkbench` — P (one-click, dmg) · 26.x Electron 重写版，读下载页 macOS 标签 · 8.0.x（`com.oracle.workbench.MySQLWorkbench`）经 `BundleIDMigration`（`isRewrite`）归到 26.x，确认面板后一键 · 无 release notes · 2026-10-16
- [x] [**Moshi Go**](app-getmoshi-desktop.md) · `app.getmoshi.desktop`（Tauri 版 `app.getmoshi.desktop.tauri` 由 `BundleIDMigration` 归到这里）— P C (one-click, tar.gz) · Moshi 的原生重写，与 Tauri 版是两个 bundle id · MyGo delta 增量更新 ✓（原生应用器 + Ed25519 签名校验，仅 tar.gz 装的副本可吃）· 全量包同样验 MyGo 签名· 真实 DMG channel-verify + duo install 两轮 ✓ · 2026-10-07 · 2026-10-13 起 Moshi Go 副本由通用 MyGoUpdateSource 应答，probe 只接 Tauri 副本
- [x] [**Cork**](eu-davidbures-cork.md) · `eu.davidbures.cork`（`com.davidbures.cork` / `com.davidbures.Cork` < 1.6.0 由 `BundleIDMigration` 归到这里）— P C (one-click zip；下载拿到首页 HTML 时 `VendorInstaller.fetchArchive` 重下，最多 4 次) · 无自更新器，读厂商为我们加的 `corkmac.app/releases.json`（2026-10-18 起；之前读的目录索引 `/RLS/` 被反抓取措施一半拦掉；GitHub release 落后）· changelog 读博客 RSS · 一键真机端到端 ✓ 2.0.2→2.0.3（加重试前 4/4 失败）· 上游 buresdv/Cork#687 · 2026-10-16（10-18 换端点）
- [x] [**Moshi（Tauri）**](app-getmoshi-desktop-tauri.md) · `app.getmoshi.desktop.tauri` — 无自己的 recipe（2026-10-11 退役）· 厂商经 Tauri feed 迁往 Moshi Go，`BundleIDMigration` 让 Tauri 副本走 Moshi Go 的 recipe（一键未真机验证）· Tauri feed 的 0.5.12 包即 Moshi Go，真包核对 ✓ · 2026-10-11
- [x] [**Jellyfin Server**](Jellyfin-Server.md) · `Jellyfin.Server` — P C (one-click) · 菜单栏启动器 + 子进程服务端，无自更新器 · 读厂商文件服务器 `latest-stable/arm64/` 索引，按比较过的版本拼不可变目录下 dmg · GitHub release 无 asset，只取说明 · rc 同 id，读作 stable（终版发布后带回 stable；rc 窗口期不推下一个 rc）· channel-verify 12.1→12.2 ✓，真机端到端待跑 · 2026-10-16
- [x] [**Krita**](org-krita.md) · `org.krita` — P C (one-click dmg) · 5.x（下载页）与 6.x（Qt 6，读发布 RSS）两条正式线共用 id，按装机主版本分 recipe · 热修复第四段只在 `CFBundleLongVersionString`，版本取前三段 · 夜构建同 id 无后缀，未接 · 4.x 是另一个 Team，一键被拒 · 真实 DMG channel-verify ✓（5.3.3/5.3.4.1/6.0.3/6.0.4.1）· 2026-10-16
- [x] [**Kiln**](com-superultra-kiln.md) · `com.superultra.kiln` — P (one-click zip) · 无自更新器（静态与运行时都核过），读产品页 `kiln-meta` 下载行的版本 · 安装固定 `latest/Kiln-mac.zip` · changelog ✗（厂商不发）· 一键真机端到端 ✓ · 2026-10-18

## Single-channel — GitHub Releases

- [x] [**Budsy**](com-nivorbit-budsy.md) · G C · 正式版 DMG，Galaxy Buds 两个旧 ID 手动迁移 · 2026-12-27
- [x] [**Deskflow**](org-deskflow-deskflow.md) · G · ARM64 DMG，须匹配团队 · 2026-12-25
- [x] [**milkup**](com-auto-plugin-milkup.md) · G · 仅提醒 · 2026-12-25
- [x] [**Notepad--**](www-itdp-cn.md) · G · 仅提醒 · 2026-12-25
- [x] [**Sparkle**](sparkle-app.md) · G · 仅提醒 · 2026-12-25
- [x] [**AYA**](io-liriliri-aya.md) · `io.liriliri.aya` — G · Stable arm64 DMG, detection only for the historical ID · 2026-12-13
- [x] [**ECHO**](io-liriliri-echo.md) · `io.liriliri.echo` — G · Stable arm64 DMG, detection only for the historical ID · 2026-12-13
- [x] [**REM**](io-liriliri-rem.md) · `io.liriliri.rem` — G · Stable arm64 DMG, detection only for the historical ID · 2026-12-13
- [x] [**TINKER**](io-liriliri-tinker.md) · `io.liriliri.tinker` — G · Stable arm64 DMG · 2026-12-13
- [x] [**NextAI Translator**](xyz-yetone-apps-openai-translator.md) · `xyz.yetone.apps.openai-translator` — G · Stable arm64 DMG · 2026-12-13

- [x] [**NipaPlay**](com-aimessoft-nipaplay.md) · G C · GitHub updates and structured notes on Classic and Next Alpha · 2026-12-14
- [x] [**BoxPlayer**](com-xbyboxplayer-app.md) · G C · GitHub updates and structured notes · 2026-12-14
- [x] [**Fluent Reader**](me-hyliu-fluentreader.md) · G C · GitHub updates and structured notes · 2026-12-14
- [x] [**Git Tree (GitTree)**](com-eslamfaisal-opengittree.md) · G C · 按版本选取通用版 DMG，结构化发布说明 · 2026-12-27
- [x] [**LobsterAI**](com-lobsterai-app.md) · `com.lobsterai.app` — G · 官方 arm64 DMG、发布说明 · 2026-12-10
- [x] [**Noda**](app-noda-mac.md) · `app.noda.mac` — G · arm64 DMG, macOS 26+ · 2026-12-14
- [x] [**PicList**](com-kuingsmile-piclist.md) · `com.kuingsmile.piclist` — G+C · arm64 DMG and release notes without download tables · 2026-12-14
- [x] [**Nagram for macOS**](xyz-nextalone-nagram.md) · Swift 直装测试版及旧 ID — G（按构建号检测、结构化日志、手动更新）· 2026-12-05
- [x] [**Nagram Desktop**](xyz-nextalone-nagram-desktop.md) · Qt Stable / Beta — G（结构化发布说明、允许摘要更新后可原位安装）· 2026-12-05
- [x] [**Changes 与 Tempo**](dev-aoyama-changes.md) · `dev.aoyama.changes` / `dev.aoyama.tempo` — G（各自正式版，通用 ZIP，结构化日志）· 2026-12-05
- [x] [**Notes Better**](io-github-nuttyartist-notes.md) · `io.github.nuttyartist.notes` — G（正式版，通用 DMG，结构化日志）· 旧模板 ID 副本手动换包 · 2026-12-05

- [x] [**AInnotator**](de-leonschwahn-ainnotator.md) · `de.leonschwahn.ainnotator` — G · Stable updates, installation and release notes · 2026-12-13
- [x] [**Coincide**](com-apoorvdarshan-coincide.md) · `com.apoorvdarshan.coincide` — G · Stable updates, installation and release notes · 2026-12-13
- [x] [**fob**](dev-fob-app.md) · `dev.fob.app` — G · Stable updates, installation and release notes · 2026-12-13
- [x] [**Live Translator**](com-livetranslator-app.md) · `com.livetranslator.app` — G · Stable updates, installation and release notes · 2026-12-13
- [x] [**MacPad**](com-nkshub-macpad.md) · `com.nkshub.macpad` — G · Stable updates, installation and release notes · 2026-12-13
- [x] [**Pesty**](com-greycorelabs-pesty.md) · `com.greycorelabs.pesty` — G · Stable updates, installation and release notes · 2026-12-13
- [x] [**Rilmazafone**](glass-kagerou-rilmazafone.md) · `glass.kagerou.rilmazafone` — G · Stable updates, installation and release notes · 2026-12-13
- [x] [**Screenshots**](click-ciromaciel-screenshots.md) · `click.ciromaciel.screenshots` — G · Stable updates, installation and release notes · 2026-12-13
- [x] [**Timbre**](studio-nazaroff-timbre.md) · `studio.nazaroff.timbre` — G · Stable updates, installation and release notes · 2026-12-13
- [x] [**Typeset**](com-deeflect-typeset.md) · `com.deeflect.typeset` — G · Stable updates, installation and release notes · 2026-12-13

- [x] [**DeskPort**](io-github-keithxc-DeskPort.md) · `io.github.keithxc.DeskPort` — G + C（Stable，macOS 26.0 起，arm64 ZIP 原地更新，Homebrew 副本由 tap 托管）· 2026-12-03
- [x] [**Flick**](app-Flick-Flick.md) · `app.Flick.Flick` — G + C（Stable，macOS 26.0 起，用户允许时按发布摘要一键更新 arm64 DMG）· 2026-12-01
- [x] [**Microsoft Freehand**](com-microsoft-freehand.md) · `com.microsoft.freehand` — G + C（Preview，用户允许时按发布摘要一键更新 arm64 DMG）· 2026-12-11
- [x] [**Quiet**](com-s1dashu-quietmd.md) · `com.s1dashu.quietmd` — G + C（Stable，arm64 ZIP 原地更新）· 2026-12-01

- [x] [**AutoWindow**](nl-carpefuturum-autowindow.md) · `nl.carpefuturum.autowindow` — G · Stable updates, installation and release notes · 2026-12-13
- [x] [**Bar27**](com-attila-krb-Bar27.md) · `com.attila-krb.Bar27` — G · Stable updates, installation and release notes · 2026-12-13
- [x] [**ItsPaint**](com-joshlin-itspaint.md) · `com.joshlin.itspaint` — G · Stable updates, installation and release notes · 2026-12-13
- [x] [**SATF**](dev-tranminhkhoi-satf.md) · `dev.tranminhkhoi.satf` — G · Stable updates, installation and release notes · 2026-12-13
- [x] [**Thrum**](studio-nazaroff-thrum.md) · `studio.nazaroff.thrum` — G · Stable updates, installation and release notes · 2026-12-13
- [x] [**TypeCue**](com-alexpo-typecue.md) · `com.alexpo.typecue` — G · Stable updates, installation and release notes · 2026-12-13
- [x] [**YummyOrange**](com-yummyorange-app.md) · `com.yummyorange.app` — G · Stable updates, installation and release notes · 2026-12-13

- [x] [**OpenMouse Desktop**](app-openmouse-desktop.md) · `app.openmouse.desktop` — G + C（Stable，arm64 DMG，用户允许时按发布摘要一键更新）
- [x] [**Cutter**](re-rizin-cutter.md) · `re.rizin.cutter` — G（Stable，ARM64 DMG，结构化日志）· 正式版和手装 RC 均跟踪正式版，只比较三段数字 · 受测 ad-hoc RC 需手动更新 · 2026-11-28
- [x] [**Gray**](com-zenangst-gray.md) · `com.zenangst.Gray` — G（Stable，VM 实测一键 0.16.0 → 0.17.0，三项结构化日志）· 2026-11-28
- [x] [**Videoquetsche**](de-aketo-videoquetsche.md) · G + C · stable · 2026-11-27

- [x] [**OpenScreens**](com-burakgon-openscreens.md) · `com.burakgon.openscreens` — G（Stable，universal DMG 一键更新）· 2026-11-23
- [x] [**Multica**](ai-multica-desktop.md) · `ai.multica.desktop` — G（Stable，arm64 DMG，旧 ID 确认后迁移）· 独立 CLI 验摘要原位更新、Homebrew 公式走 Brew · 2026-11-23
- [x] [**Trina AX**](com-treesoop-mycel.md) · `com.treesoop.mycel` — G（公开 Stable，universal DMG，一键及旧团队重连 VM 验证）· 2026-11-23

- [x] [**Exo**](build-miguel-Exo.md) · `build.miguel.Exo` — G（Stable，Developer ID 签名的 arm64 DMG）
- [x] [**Mithka（GitHub）**](ad-neko-mithka.md) · `ad.neko.mithka` — G（Stable，arm64 / universal ZIP，用户允许时按发布摘要一键更新）
- [x] [**Codiff**](dev-nkzw-tech-codiff.md) · `dev.nkzw-tech.codiff` — G（arm64 ZIP 一键安装、结构化日志）· 2026-11-16
- [x] **RustDesk** · `com.carriez.rustdesk` — G C (one-click) · ✓ src=GitHub
- [x] **GitHub Desktop** · `com.github.GitHubClient` — G · ✓ src=GitHub
- [x] **Stats** · `eu.exelban.Stats` — G (one-click) · ✓ src=GitHub · [audit](eu-exelban-Stats.md)
- [x] **DBeaver** · `org.jkiss.dbeaver.core.product` — G · ✓ src=GitHub
- [x] **Beekeeper Studio** · `io.beekeeperstudio.desktop` — G · ✓ src=GitHub
- [x] [**KeePassXC**](org-keepassxc-keepassxc.md) · `org.keepassxc.keepassxc` — G (one-click) · ✓ src=GitHub · snapshot 共享 bundle id，完全无签名 → **一键永久不可**，检测已可行（#93 已解决），尚未接 recipe（issue #95）
- [x] [**Insomnia**](com-insomnia-app.md) · `com.insomnia.app` — G C (one-click) · ✓ src=GitHub · changelog=insomnia.rest(`__NEXT_DATA__` JSON) · 修 stable 跨渠道误推（pattern 加 `$` 锚，2026-06-06）· beta 的 `-beta.N` 已可识别但尚未接 rule；alpha 仍受阻
- [x] **Pearcleaner** · `com.alienator88.Pearcleaner` — G · ✓ src=GitHub
- [x] [**OpenLogi**](org-openlogi-openlogi.md) · `org.openlogi.openlogi` — G (**一键 arm64 dmg**) · Homebrew `auto_updates:true` 会让位 · **端到端验过**：装 0.8.2 → 一键到 0.8.3 ✓ · ⚠️ 包无 stapled ticket（厂商习惯，闸不查装订）、`CFBundleVersion` 是时间戳（远端 build 恒 nil，只比 marketing）· 2026-09-03
- [x] **Macs Fan Control** · `com.crystalidea.macsfancontrol` — G · ✓ src=GitHub
- [x] **Alcove** · `com.henrikruscon.Alcove` — P(stable, detection-only) · ✓ src=Vendor `download.tryalcove.com/latest`（GitHub 镜像滞后已删；`update.tryalcove.com` 2026-07-29 起 NXDOMAIN，recipe 已改指 `/latest`）· 公开下载是滞后的 trial 构建（metadata 1.7.9 时 dmg 仍 1.7.7）故**不给一键** · 授权用户走 `AlcoveUpdateSource`（changelog + published_at + 一键）· 2026-07-29
- [ ] **Zen Browser** · `app.zen-browser.zen` — G C · (not installed; prerelease-tag channel, not a pure single-channel sweep target)
- [x] [**OpenCode Desktop**](ai-opencode-desktop.md) · `ai.opencode.desktop` — G C (one-click, native arch dmg) · real DMG verified ✓ · 2026-08-17
- [x] [**OpenChamber**](dev-openchamber-desktop.md) · `dev.openchamber.desktop` — G（one-click dmg ✓ 端到端）· v2-preview prerelease 被读成 stable · changelog 结构化 ✓ · old→new 真包验证 ✓ · 2026-10-08
- [x] [**Jan**](jan-ai-app.md) · `jan.ai.app` — G（one-click universal zip ✓ 端到端）· 0.8.5 起只给 arm64，Intel 停在 0.8.4 · nightly（独立 id）VendorProbe 一键 ✓ 端到端 · old→new 真包验证 ✓ · 2026-10-08
- [x] [**ChatGPT Classic**](com-openai-chat.md) · `com.openai.chat` — P (**detection-only**) · 真包 1.2026.184 挂载验证 ✓ · 一键**撤销**：vendor pkg 不声明任何 `.app` 目的地，`PackageInstaller` 的目的地闸 fail-closed 必拒；且其 postinstall 会把 app 搬到 `/Applications/ChatGPT Classic.app` 并自行重启 · **也没有 changelog**：appcast 的 `<description>` 是厂商推广新版 ChatGPT 的文案，不是发布说明 · 2026-09-03
- [x] [**Microsoft 365 Copilot**](com-microsoft-m365copilot.md) · `com.microsoft.m365copilot` — P (one-click pkg, versionIsBuild) · 真包 pkg 展开验证 ✓（short `1.2608` / build `1.2608.0301`，payload 含 `com.microsoft.autoupdate`）· **无 changelog**：learn.microsoft 的 release-notes 页按日期×产品组织，全页 `1.2608` 出现 0 次 · 2026-09-03
- [x] [**Qoder IDE**](com-qoder-ide.md) · `com.qoder.ide` — P C (one-click arm64 zip) · VS Code fork，走 VS Code 更新协议（`center.qoder.sh/algo`），**端点是条件式的**（当前 commit → 204 空 body），故用 `latest` 哨兵 · 按 `machineId` 灰度，读 app 自己 `storage.json` 里的 id · 真包 1.28.0 解包验证 ✓（Team T27K5A5ZWD）· changelog 走 docs 站（正则匹到 108 条，面板按 `maxEntries` 默认显示 40 条），**不用** `qoder.com/changelog`（RSC payload 混了所有产品和两种语言）· 2026-09-06
- [x] [**Qoder CN IDE**](com-aliyun-lingma-ide.md) · `com.aliyun.lingma.ide` — P C (one-click arm64 zip, `versionTemplate`) · 国内版 IDE，与 Qoder IDE 同源同 commit，但 Team `9DFNGU9AK5`、更新服务器、说明页都分开 · 走 `/api/qodercn/update/…/latest`（抓包得到；VS Code 原路径是 Lingma 的旧表）· 按 `machineId` 灰度，读 app 自己 `storage.json` 里的 id（同国际版）· 回答里的 `lastest` zip 在 CDN 边缘滞后一版，故按版本拼地址 · 2026-09-22
- [x] [**Qoder**](com-qoder-app.md) · `com.qoder.app` — P C (one-click arm64 zip) · **与 Qoder IDE 是两个 app，不是改名**（官方论坛证实并存），Team 也不同（B6U242QL73）· 版本读厂商自己的 `manifest.json` · 一键装的是不套壳的 `Qoder-mac-arm64.zip`，不是下载页给人的 installer 壳 · changelog 与 IDE 共用一个 entry pattern（同一套 docs 构建）· 2026-09-06
- [x] [**WhatCable**](uk-whatcable-whatcable.md) · `uk.whatcable.whatcable` — G(stable/beta，两轨一键 zip) · 共享 bundle id **和资产名**（两轨都叫 `WhatCable.zip`），beta 由版本后缀 `-beta.N` 分流；beta rule **也收 stable tag**（毕业版 + 防「厂商停发 beta 就永久红」），所以 channel proof 锚的是请求（`usePrereleases` + `versionPattern`）而不是 artifact · 真包 1.4.0 + 1.5.0-beta.8 解包验证 ✓（Team M4RUJ7W6MP）· changelog 走 GitHub release body，无需 recipe · app 内 `receiveBetaUpdates` 开关未读，缺口记在 CHANNEL_COVERAGE_TODO §2b · 2026-09-06 · 改名前的 `com.bitmoor.whatcable`（< 0.6.0）经 `BundleIDMigration` 归到 stable rule，真机一键两轮 ✓ · 2026-10-14
- [x] [**Cline Desktop**](bot-cline-app.md) · `bot.cline.app` — P(stable/beta，两轨一键 `.app.tar.gz`) · **两轨是两个独立 bundle id**（beta = `bot.cline.app.beta`），pattern A，无需 ChannelBinding · 端点是 Tauri updater 的 `latest.json`，**地址由各轨二进制的 `strings` 证明**（`desktop-latest` / `desktop-beta` 两个滚动 tag）· **不走 GitHub 源**：`cline/cline` 单仓四产品，`/releases/latest` 会翻到别的产品，列表端点无 `Last-Modified`，且 beta 轨周期性停更 · changelog 走 GitHub release body，新增 `tagPattern` 把另外三条产品线挡掉（不挡会多出 20 条外来条目）· 两轨真包下载解包验证 ✓（Team 6F2AYU54ZH，notarized，universal）· 2026-09-12
- [x] [**Yaak**](app-yaak-desktop.md) · `app.yaak.desktop` — G(stable/beta，两轨一键 arm64 dmg) · 共享 bundle id，beta 由版本后缀 `-beta.N` 分流（`detect` 第 4 步），两轨各自锚死资产名 · changelog 走 GitHub release body 的结构化解码，两轨分开 · ⚠️ 厂商 2025-11-11 改过 macOS 资产名（此前是 `_aarch64_darwin.dmg`），最新 100 条里最老的 8 条是旧名，现有 pattern 不收——按新旧边界钉在用例里 · 2026-09-06
- [x] [**Memoh Desktop**](ai-memoh-desktop.md) · `ai.memoh.desktop` — P (one-click arm64 zip + feed sha512) · 真包 2026.9.16-1 解包验证 ✓（Team P9R669C27U，notarized）· bundle 的 `app-update.yml` 写着 `channel: 1`，通用 Electron 源拿 `1-mac.yml` 会 404，所以用 recipe 读 `latest-mac.yml` · changelog: OSS 仓库 GitHub releases（条目保留 `v` tag，编号与桌面版不同）· 一键真机端到端 ✓ 2026.10.5-1→2026.10.19-1（不运行 + 运行中，复用停放 zip）· 同 id 的 OSS GitHub 0.x 构建（含带本地 server 的 Memoh Local）只检测（`OneClickGate`）· 2026-10-19
- [x] [**Chatbox**](xyz-chatboxapp-app.md) · `xyz.chatboxapp.app` — P (one-click arm64 dmg + feed sha512) · **端到端验过**：装 1.22.6 → 一键到 1.23.1，日志里 `verifyingSignature` 证明 sha512 闸真的跑了 ✓ · **已接 changelog**（厂商 changelog 页，30 条，验过不吃 download 链接）· 2026-09-03
- [x] [**AnythingLLM**](com-anythingllm.md) · `com.anythingllm` — P (one-click arm64 dmg) · 真包 1.16.1 挂载验证 ✓ · **已接 changelog**（GitHub releases，`version.txt` 与 tag 同号；`docs.anythingllm.com/changelog` 404 不是源）· 2026-09-03
- [x] [**T3 Code**](com-t3tools-t3code.md) · `com.t3tools.t3code` — G(alpha/beta/nightly) · Beta 主发布轨新增，历史 Alpha 兼容与 Nightly 保留；preview 未覆盖 · VM 验证见审计 · 2026-11-15
- [x] [**Kun**](com-xingyuzhong-deepseekgui.md) · `com.xingyuzhong.deepseekgui` — G (one-click arm64 dmg) · 真包 v0.3.7 挂载验证 ✓ · 2026-08-30
- [x] [**Reviu**](com-jorisgallot-reviu.md) · `com.jorisgallot.reviu` — G (one-click arm64 dmg) · 真包 v1.4.0 挂载验证 ✓ · 一键 1.3.0→1.4.0 端到端 ✓ · 2026-09-29
- [x] [**Obelisk**](com-obelisk-app.md) · `com.obelisk.app` — G (**detection-only**：0.2.2 为 ad-hoc 签名) C (GitHub releases) · 真包 v0.2.2 挂载验证 ✓ · 下一版起 bundle 自带 Sparkle feed，待复验 · 2026-10-02
- [x] [**diri**](com-dirijor-diri.md) · `com.dirijor.diri` — G (one-click universal zip) C (GitHub releases) · 真包 v0.9.1 解包验证 ✓（Team A56RVNJ69X）· 一键 0.9.0→0.9.1 端到端 ✓ · 2026-10-04
- [x] [**CrystalFetch**](llc-turing-CrystalFetch.md) · `llc.turing.CrystalFetch` — G (one-click universal dmg; MAS 副本走商店) · 真包 v2.2.0 挂载验证 ✓ · 2026-09-29
- [x] [**Neovide**](com-neovide-neovide.md) · `com.neovide.neovide` — G (one-click arm64 dmg) · 真包 0.16.2 挂载验证 ✓ · channel-verify 0.16.1→0.16.2 ✓ · 2026-09-29
- [x] [**MacDown 3000**](app-macdown-macdown3000.md) · `app.macdown.macdown3000` — G (one-click universal dmg) · 真包 v3000.0.7 挂载验证 ✓（rc/beta 是 prerelease 轨，未接入）· 2026-09-29
- [x] [**MeetingBar**](leits-MeetingBar.md) · `leits.MeetingBar` — G+H+MAS (one-click universal dmg) · 真包 v4.11.6 挂载验证 ✓（V5 预发布轨同 bundle id 无信号，未接入）· 2026-09-29
- [x] [**Finicky**](se-johnste-finicky.md) · `se.johnste.finicky` — G (one-click universal dmg) · 真包 v4.2.2 挂载验证 ✓（alpha/beta 是 prerelease 轨，未接入）· 2026-09-29
- [x] [**Cryptomator**](org-cryptomator.md) · `org.cryptomator` — G (one-click arm64 dmg) · 真包 1.19.3 挂载验证 ✓（alpha/beta/rc 是 prerelease 轨，未接入）· 2026-09-29
- [x] [**Secretive**](com-maxgoedjen-Secretive-Host.md) · `com.maxgoedjen.Secretive.Host` — G + 一键 zip（换包后重启内嵌 SSH agent 登录项，`loginItemAgentRestarts`；不是 launchd 作业的 agent 不动、只报告）· 真机 3.0.4 → 4.0.0 一键后 SSH 签名 ✓（主 app 关着与开着两种） · 2026-10-19
- [x] [**OpenInTerminal**](wang-jianing-app-OpenInTerminal.md) · `wang.jianing.app.OpenInTerminal` — G (one-click universal zip) · 真包 v2.3.9 解压验证 ✓ · 2026-09-29 · 改名前旧 id `wang.jianing.OpenInTerminal`（≤ 2.0.5）有意不覆盖：`BundleIDMigration` 会连一键一起开，而新版读不到旧 id 域里的设置；只检测规则挡不住同仓库 Lite 的 tag · 2026-10-14
- [x] [**DSH Desktop / DSH NEXT**](ai-deepseek-dsh-desktop.md) · `ai.deepseek.dsh.desktop` / `…desktop.next` — G(stable + NEXT，两条规则，各自支持一键安装；NEXT 支持通用与拆分 DMG) · 真包 stable v2.0.17、NEXT v2.0.21-next 与 v2.0.24-next arm64 挂载验证 ✓ · 2026-11-20
- [x] [**Meetily**](com-meetily-ai.md) · `com.meetily.ai` — G (one-click arm64 dmg) · 真包 v0.4.0 挂载验证 ✓ · 2026-08-30
- [x] [**Paseo**](sh-paseo-desktop.md) · `sh.paseo.desktop` — G (one-click arm64 dmg) · 真包 v0.6.1 挂载验证 ✓（beta 是 prerelease 轨，未接入）· 2026-08-30
- [x] [**OpenSuperWhisper**](ru-starmel-OpenSuperWhisper.md) · `ru.starmel.OpenSuperWhisper` — G (one-click arm64 dmg) · 真包 0.1.0 挂载验证 ✓ · 2026-08-30
- [x] [**AgentsView**](io-agentsview-desktop.md) · `io.agentsview.desktop` — G (one-click arm64 dmg) · 真包 v0.41.1 挂载验证 ✓ · 2026-08-30
- [x] [**GitHub Copilot**](com-github-githubapp.md) · `com.github.githubapp` — G (one-click arm64 dmg) · 真包 v1.1.14 挂载验证 ✓ · 2026-08-30
- [x] [**FluidVoice**](com-FluidApp-app.md) · `com.FluidApp.app` — G (one-click universal dmg) · 真包 v1.6.9 挂载验证 ✓ · 2026-08-30
- [x] [**Helium**](net-imput-helium.md) · `net.imput.helium` — G (one-click arm64 dmg) · 真包 0.16.2.1 挂载验证 ✓ · **已改走 vendor 自己的 appcast**（`SparkleFeedCatalog` 补 feed 地址——包里没有 `SUFeedURL`，Sparkle 嵌在 Chromium framework 里）：stable+beta 两轨 + delta（40MB vs 124MB 全量），渠道由装机 build 在 feed 里反查得出、不读厂商偏好；GitHub rule 留作兜底。changelog 因此改走 catalog 兜底页 · 2026-08-31
- [x] [**Claude Status Bar**](com-local-claudestatusbar.md) · `com.local.claudestatusbar` — G (one-click dmg) · 真包 v0.4.4 挂载验证 ✓ · 有一个孤立 prerelease tag `v0.4.0-beta.1`，**决定不接** · 2026-08-31
- [x] [**claude-devtools**](com-claudecode-context.md) · `com.claudecode.context` — G (one-click arm64 dmg) · 真包 v0.5.0 挂载验证 ✓（GitHub 胜、up to date、release 正文即 changelog；`v0.4.13` 其实是 prerelease，原文说「全部非 prerelease」有误）· 2026-08-31
- [x] [**Ollama**](com-electron-ollama.md) · `com.electron.ollama` — C + V（官方默认端点与 ZIP 一键安装，Preview 包夜扫）
- [x] [**Petex**](ad-neko-petex.md) · `ad.neko.petex` — G (**detection-only**) · 真包 v1.0.10 arm64 dmg 挂载验证 ✓ · 产物 ad-hoc 签名、无 Team ID、`--deep --strict` 与 `spctl` 各退 1 → **一键永久不可** · 厂商不写发布说明（release 正文只有一行 `Full Changelog`），**changelog 结构化无从做起**，不加 recipe · patch 位是 commit height（每次推 master 发一版）· 2026-09-16
- [x] [**Cua Driver**](com-trycua-driver.md) · `com.trycua.driver` — G (one-click `darwin-universal.tar.gz`) · **本机装了真包、钉旧版 0.28.1 → `duo install` 升回 0.28.2 走通**（inode 变、Team YCK386LBJ7 不变、`--deep --strict` 与 `spctl` 各退 0、厂商自己的 `cua-driver doctor` 六项全绿）· ⚠️ **stable tag 全部被厂商标成 prerelease**（monorepo 的 "Latest" 指针之争，厂商在 release 正文里写明），`/releases/latest` 会答成 `sandbox-v0.8.0` —— **必须 `usePrereleases`** · ⚠️ nightly tag **内含**一个完整 stable tag，不锚就每夜读出一个没发布的版本 · changelog 走内联解析（`.gitHubReleases` recipe 在这里恒得 0 条目，prerelease 闸）· stable 和 nightly 分别按 tag 前缀取 `matching-refs`，按数字排序后取对应 release，避免其他产品发版挤出列表页· **nightly 轨也已接**：轨道在磁盘上不可分辨（三份真包的 short/build 全是裸 base），唯一信号是 `~/.cua-driver/release-channel`，`CuaDriverChannel` 是本 registry 第一个读普通文本文件的 binding；nightly rule 只能捕 base 版本，**同 base 内的后续 nightly 看不见（实测 52% 的 nightly 才会提示）**；分叉态（意图 nightly / 装的 stable）端到端验过，duo 把它带回 nightly 轨 ✓ · 2026-09-16
- [x] [**Tinycast**](com-tinycast-app.md) · `com.tinycast.app` — G(stable/beta，**detection-only**) · beta 是独立 bundle id `com.tinycast.app.beta`，tag `-beta.N` 锚死、不收 stable tag · 真包 0.10.23 + 0.11.1-beta.96 zip 解包验证 ✓ · 两轨自签名、无 Team ID、`spctl` 拒 → **一键不可** · changelog 走 GitHub release body · 2026-09-17
- [x] [**PhotoCraft**](ai-storyteller-photocraft.md) · `ai.storyteller.photocraft` — G (one-click universal dmg) · 真包 v0.2.0 挂载验证 ✓ · 一键端到端 ✓（rc 轨未接入）· 2026-10-07
- [x] [**VectorCraft**](ai-storyteller-photocraft.md) · `ai.storyteller.vectorcraft` — G (one-click universal dmg) · 真包 v0.3.1 挂载验证 ✓ · 一键端到端 ✓（rc 轨未接入）· 2026-10-07
- [x] [**FilmCraft**](ai-storyteller-photocraft.md) · `ai.storyteller.filmcraft` — G (one-click universal dmg) · 真包 v0.2.1 挂载验证 ✓ · 一键端到端 ✓（rc 轨未接入）· 2026-10-07
- [x] [**LightCraft**](ai-storyteller-photocraft.md) · `ai.storyteller.lightcraft` — G (one-click universal dmg) · 真包 v0.2.1 挂载验证 ✓ · 一键端到端 ✓（rc 轨未接入）· 2026-10-07
- [x] [**PdfCraft（原 PrintCraft）**](ai-storyteller-photocraft.md) · `ai.storyteller.pdfcraft`（≤0.2.1 为 `ai.storyteller.printcraft`，`BundleIDMigration` 登记）— G (one-click universal dmg) · 仓库改名 `storytold/pdfcraft` · 真包 v0.4.0 挂载验证 ✓ · 一键端到端 0.2.1→0.4.0 ✓（两轮，含运行中重启与设置迁移）（rc 轨未接入）· 2026-10-09
- [x] [**EffectCraft**](ai-storyteller-photocraft.md) · `ai.storyteller.effectcraft` — G (one-click universal dmg) · 真包 v0.3.1 挂载验证 ✓ · 一键端到端 ✓（rc 轨未接入）· 2026-10-07
- [x] [**DesignCraft**](ai-storyteller-photocraft.md) · `ai.storyteller.designcraft` — G (one-click universal dmg) · 真包 v0.2.1 挂载验证 ✓ · 一键端到端 ✓（rc 轨未接入）· 2026-10-07
- [x] [**Spotifast**](rocks-spotifast-Spotifast.md) · `rocks.spotifast.Spotifast` — G (one-click universal dmg) · 真包 0.10.0/0.11.2/0.12.0 挂载验证 ✓ · 一键端到端 ✓（不运行 + 运行中）· 改名前旧 id `me.paolino.fastpotify` 只检测 · changelog 结构化 ✓ · 2026-10-07
- [x] [**Cindy**](com-xd-cindy.md) · `com.xd.cindy` / `com.xd.cindycn` — G (one-click arm64/x64 dmg，国际版/国内版分 Team) · 真包挂载验证 ✓ · 一键端到端 ✓（两版；不运行 + 运行中）· 无资产的 `v1.0.0` 快照靠 dmg 锚挡（变异测试）· changelog 走 ChangelogRecipe ✓ · beta 轨 ✓（`CindyChannel` 读 app 的 `update-channel-settings.json`，真 app 拨开关取证）· 2026-10-07
- [x] [**Lokii**](com-lokii-app.md) · `com.lokii.app` — G (**digest-only**，ad-hoc 签名) · 4 个真包核对封印/标识/版本/digest ✓ · 一键端到端 ✓（设置关闭→拒绝；打开→installed） · **changelog 无从结构化**（厂商正文只有一句） · 2026-10-07
- [x] [**Herdr**](so-pen-herdr-gpui.md) · `so.pen.herdr-gpui` — G (one-click universal dmg) · 日期版本 `vYYYYMMDD.N` · 真包 20261007.1/.2 挂载验证 ✓ · 一键端到端 ✓（不运行 + 运行中）· changelog 结构化 ✓ · 2026-10-07
- [x] [**Search**](com-officecommun-search.md) · `com.officecommun.search` — G (one-click arm64 dmg，1.0.5 起另有 `Search-Intel.dmg`) · 真包 1.0.3/1.0.4 挂载验证 ✓ · 一键端到端 ✓（不运行 + 运行中；自研更新器启动即换 bundle）· changelog 结构化 ✓ · 2026-10-09
- [x] [**disktree**](io-github-tobi-disktree.md) · `io.github.tobi.disktree` — G (**digest-only**，ad-hoc 签名，arm64/x86_64 分 arch zip) · 4 个真包核对封印/标识/版本/digest ✓ · 一键端到端 ✓（设置关闭→拒绝；打开→installed） · changelog 结构化 ✓（GitHub 自动生成的 PR 列表，无厂商小节） · 2026-10-12
- [x] [**Disktree NSH**](com-huacnlee-disktree.md) · `com.huacnlee.disktree` — G（digest-only，普通 arm64 tar.gz）· 独立于 tobi GPUI 产品，无 ID 迁移 · 真包 0.1.0/0.1.7/0.1.8 channel-verify ✓ · VM 原生一键 0.1.7→0.1.8、配置保留与启动 ✓ · changelog 结构化 ✓ · 2026-11-15
- [x] [**Plexo**](com-plexo-app.md) · `com.plexo.app` — G (one-click arm64/x64 dmg，`v1.0.0-rc.N` 保留后缀) · 真包 rc.14/rc.15 挂载验证 ✓ · 一键端到端：rc.14（未签名）→ 拒绝 ✓，**rc.15 → 下一签名版未跑**（只有一个签名版） · changelog 结构化 ✓ · 单轨（settled from source） · 2026-10-12
- [x] [**RustGIS**](org-rustgis-RustGIS.md) · `org.rustgis.RustGIS` — G (one-click arm64/x86_64 dmg) · 真包 0.1.0 两个架构挂载验证 ✓ · **一键端到端未跑**（只有 v0.1.0 一个 release） · changelog 结构化 ✓ · 单轨（settled from source） · 2026-10-13
- [x] [**MuseScore Studio 4**](org-musescore-MuseScore.md) · `org.musescore.MuseScore` — G (one-click universal dmg，主版本钉在 4：5.x 换 bundle id) · 真包 4.0.0/4.2.1/4.7.4/4.7.5 挂载验证 ✓ · channel-verify 4.7.4→4.7.5 ✓ · 一键真机端到端 ✓ 4.7.4→4.7.5 · changelog 结构化 ✓（只有最新一条） · MuseScore 3 同 bundle id：提示 4.x、不给一键（`OneClickGate` 按已装版本 `^4\.`） · Testing 预发布读成 stable，Nightly 读成 nightly 不推 · 2026-10-16
- [x] [**MusicBrainz Picard**](org-musicbrainz-Picard.md) · `org.musicbrainz.Picard`（2.0.x 的 `org.musicbrainz.picard` 由 `BundleIDMigration` 归到这里）— G (one-click arm64 dmg + GitHub digest) C · 真包 3.0.1/3.0.2 channel-verify ✓（另验 3.0.0rc4、2.13.3、2.0.4）· beta 轨（同 id）未接（偏好 `update_level` 位置已真机确认）· 一键真机端到端 ✓ 3.0.1→3.0.2 · 2026-10-16
- [x] [**Obelus**](io-github-obelus-editor-obelus.md) · `io.github.obelus-editor.obelus` — G (**digest-only**，ad-hoc 签名，universal2 `.app.zip`) · 3 个真包核对封印/标识/版本/digest ✓ · 一键端到端 ✓（设置关闭→拒绝；打开→installed） · changelog 结构化 ✓ · `install.sh`/mise 装的 `ob`/`obg` 裸二进制未接 · 2026-10-19
- [x] [**AstrLink**](com-astrlink-desktop.md) · `com.astrlink.desktop` — G (one-click aarch64/x64 dmg) · 真包 0.2.4 x64 / 0.2.5 / 0.2.6 两个架构挂载验证 ✓ · 一键端到端：0.2.5 → 0.2.7 ✓（不运行、运行中 + `duo restart` 两轮） · changelog 结构化 ⚠（`中文` / `English` 两节，每条出现两次） · **preview 轨未接**（app 内开关，尚无 pre-release） · 2026-10-13
- [x] [**yomado**](dev-chekusu-yomado.md) · `dev.chekusu.yomado` — G (one-click arm64 zip，**每个 release 都标 prerelease**，`usePrereleases` 读列表) · 真包 0.3.1/0.3.2/0.3.3 验证 ✓（0.3.2 → 0.3.3、0.3.3 up to date） · **一键只对 0.3.3 起的副本**（0.3.1/0.3.2 ad-hoc 签名，Team 闸拒绝） · 一键端到端：0.3.2（ad-hoc）→ 拒绝 ✓，**0.3.3 → 下一签名版未跑**（只有一个签名版） · changelog 结构化 ✓（厂商无小标题；0.3.1/0.3.2 正文无条目） · 单轨（settled from source） · 2026-10-13
- [x] [**Swifty Download Manager**](top-kyleye-swifty-download-manager-app.md) · `top.kyleye.swifty-download-manager-app` — G (one-click zip) · 真包 0.4.0/0.5.1/0.6.0 验证 ✓ · 一键端到端：0.5.1 → 0.6.0 不运行 ✓、运行中 ✓ · changelog 结构化（分节保留）· 单轨（settled from source）· 2026-10-15
- [x] [**MC Download Manager**](com-mesutcevik-mcdownloadmanager.md) · `com.mesutcevik.mcdownloadmanager` — G (one-click dmg) · 真包 1.0.0–1.3.0 验证 ✓ · 一键端到端：1.2.0 → 1.3.0 ✓，1.0.0（ad-hoc）→ 拒绝 ✓ · changelog 结构化（加粗段落分节被平铺）· 单轨（settled from source）· 2026-10-15
- [x] [**Loop**](com-MrKai77-Loop.md) · `com.MrKai77.Loop` — G (one-click universal zip) · 真包 1.0.0–1.4.2 验证 ✓ · 一键真机端到端 ✓ 1.4.1→1.4.2 · changelog 结构化（分节保留）· **Development 轨未接**（滚动 prerelease，版本只在 release 名字里；dev 副本判为 `.dev`，不再被推 stable）· 2026-10-16
- [x] [**Zettlr**](com-zettlr-app.md) · `com.zettlr.app` — G(stable/beta，one-click arm64/x64 dmg) · 真包 4.7.0/4.8.0/4.0.0-beta.5 挂载验证 ✓ · 一键真机端到端 ✓ 4.7.0→4.8.0 · changelog 走 ChangelogRecipe ✓ · beta 轨 ✓（`ZettlrChannel` 读 `config.json` 的 `checkForBeta`，真机 4.8.0 拨开关已确认写入）· nightly 只识别不推（Pattern D）· 0.x 旧 id `com.zettlr.www` 仅检测 · 2026-10-16
- [x] [**KnockKnock**](com-objective-see-KnockKnock.md) · `com.objective-see.KnockKnock` — G (one-click universal zip) · 真包 3.9.8/4.0.3/4.1.0 验证 ✓（4.0.3 → 4.1.0、4.1.0 up to date） · 一键真机端到端 ✓ 4.0.3→4.1.0 · changelog 结构化 ✓（4.1.0；`☑️` 风格旧正文带赞助行） · 单轨（settled from source；v3.9.x 是历史 pre-release） · 2026-10-16
- [x] [**macUSB**](com-kruszoneq-macUSB.md) · `com.kruszoneq.macUSB` — G (one-click 通用 dmg；bundle 内有 SMAppService LaunchDaemon helper，app 换版本后自动重注册) · 真包 2.4/2.5 挂载验证 ✓（2.4 → 2.5、2.5 up to date） · 一键真机端到端 ✓ 2.4→2.5 · changelog 结构化 ✓ · 单轨（settled from source） · 2026-10-16
- [x] [**Flycut**](com-generalarcade-flycut.md) · `com.generalarcade.flycut` — G (one-click universal zip；release.yml 下一版改出 `Flycut.dmg`，届时 kind 要改 `.dmg`) · 真包 1.8–1.9.6 验证 ✓（1.9.4 → 1.9.6、1.9.6 up to date） · 一键端到端 ✓ · changelog 结构化 ✓（无小标题） · MAS 副本同 id，归 MAS 源 · 单轨 · 2026-10-16
- [x] [**xbar**](com-xbarapp-app.md) · `com.xbarapp.app` — G (one-click universal dmg，每个 2.x tag 都是 `vX.Y.Z-beta` 且不标 prerelease，pattern 保留后缀) · 真包 v2.1.6-beta/v2.1.7-beta 挂载验证 ✓ · 一键端到端 ✓ · changelog 结构化 ✓ · 单轨（settled from source）· v2.0.40 前 bundle id 逐版不同、BitBar 另一产品，均不覆盖 · 2026-10-16
- [x] [**SwitchHosts**](net-oldj-switchhosts.md) · `net.oldj.switchhosts` — G(stable/beta，两轨一键 universal dmg；beta rule 同 WhatCable 也收 stable tag，channel proof 锚请求) · Tauri v5，app 自己的 updater 只读 `/releases/latest` 的 `latest.json`，无 beta 开关 · 旧 id `SwitchHosts`（≤ 4.2.0，Electron）经 `BundleIDMigration` 归到 stable rule · 真包 3.5.8/4.0.3/4.1.2/4.2.0/4.3.0/5.0.1/5.0.2/5.0.3-beta.3 挂载验证 ✓（Team J5J6USUX2F）· bundle 内有 SMAppService LaunchDaemon `swh_helper` · 真机端到端 ✓ 5.0.1 → 5.0.2 · changelog 结构化 ✓ · 2026-10-16
- [x] [**Open Screen Sharing**](io-nekohasekai-screensharing.md) · `io.nekohasekai.screensharing` — G (one-click pkg，系统 Installer) · 真包 1.0.0/1.0.1 channel-verify ✓ · 一键端到端 ✓（不运行 + 运行中 + `duo restart`） · changelog 结构化 ✓（厂商正文无小节） · nightly 轨 ✓（V，`OpenScreenSharingChannel` 读 group 容器 SQLite，要完全磁盘访问；真 app 拨开关取证，一键端到端 ✓） · 2026-10-17
- [x] [**PennyBar**](dev-pennybar-PennyBar.md) · `dev.pennybar.PennyBar` — G (one-click dmg) · 无自更新器 · 只有 v0.1.0 一个 release · changelog ✗（厂商正文只有 Full Changelog 链接）· 一键真机端到端 ✓ · 2026-10-19
- [x] [**Git Switch**](dev-xinan-git-switch.md) · `dev.xinan.git-switch` — G (one-click zip) · 无自更新器 · 只有 v1.0.1 一个 release；版本号写死在 Xcode 工程、不随 tag 盖章 · changelog ✗（厂商正文只有 Full Changelog 链接）· 一键真机端到端 ✓ · 2026-10-19
- [x] [**TaskExplorer**](com-objective-see-taskexplorer.md) · `com.objective-see.taskexplorer` — G (one-click universal zip) · 无自更新器（只提示） · 真包 2.1.0/3.0.0/3.1.0 channel-verify ✓（3.0.0、2.1.0 → 3.1.0，3.1.0 up to date） · 2.x 的 `com.objective-see.TaskExplorer` 经 `BundleIDMigration` · 含 Endpoint Security 系统扩展（已激活的扩展换包后去留未验证） · 一键端到端 ✓ 3.0.0 → 3.1.0（不运行） · changelog 结构化 ✓（多一条赞助行） · 2026-10-20
- [x] [**Lapce**](io-lapce.md) · `io.lapce` — G (one-click universal dmg) · 自研更新器（点「Restart to update」才下载） · 真包 0.4.5/0.4.6 channel-verify ✓（0.4.5 → 0.4.6、0.4.6 up to date） · changelog 结构化 ✓（Features/Changes / Bug Fixes） · **nightly 只识别不推**（同 id 同 plist，`LapceBuild` 读可执行文件里的 `Lapce-Nightly`；只护 GitHub 路径，cask 装后换成 nightly 的副本仍被推 stable cask） · v0.0.6–v0.2.0 的 `0.10.0-dev` 副本不检测 · 一键端到端 ✓ 0.4.5 → 0.4.6（不运行） · 2026-10-20
- [x] [**Harp**](com-dominikmartn-Harp.md) · `com.dominikmartn.Harp` — G (one-click arm64 dmg) · Warp 的 `oss` 分支，无自更新器 · 真包 0.1.0/0.1.1 channel-verify ✓ · 一键端到端 ✓ 0.1.0 → 0.1.1（不运行 + 运行中 + `duo restart`） · changelog 结构化（列表前的改动段落被解析器丢掉） · 2026-10-20
- [x] [**Hoppscotch**](io-hoppscotch-desktop.md) · `io.hoppscotch.desktop` — G (one-click arm64 dmg，Cloud 与 Self-Host 第二代副本各装各的 dmg；第一代、x64 副本由 OneClickGate 仅检测) · Tauri 自更新器（内存下载，不停放） · 真包 26.8.2/26.9.0 channel-verify ✓ · changelog 结构化但只有一行 bump 说明 · 一键端到端 ✓ Cloud 两轮、加 Self-Host 规则后 Self-Host 与 Cloud 各一轮（装上的可执行文件与各自厂商包逐字节相同） · 2026-10-22
- [x] [**Tropy**](org-tropy-tropy.md) · `org.tropy.tropy` — G(stable/beta，两轨一键 arm64 zip) · beta 是独立 bundle id `org.tropy.tropy-beta`，tag `-beta.N` 锚死 · Squirrel.Mac 自更新（启动即下载、ShipIt 暂存，Relaunch 路线认得，Stash 不读） · 1.9.0 及以前无 `v` 的旧 tag 用 `^v?` 收 · 真包 1.17.2/1.17.3、beta.5/beta.6 channel-verify ✓ · changelog stable 结构化 ✓、beta 厂商正文空 · 一键端到端 ✓ stable 两轮（运行中让路给自己暂存的同版本；退出慢，`duo restart` 报存盘框但更新照样装上） · 2026-10-22
- [x] [**Hyper**](co-zeit-hyper.md) · `co.zeit.hyper` — G (one-click arm64 dmg) · Squirrel.Mac 自更新（`releases.hyper.is` Hazel 风格 feed，会停放、退出时换包） · 真包 3.4.0/3.4.1 channel-verify ✓（3.4.0 → 3.4.1、3.4.1 up to date） · tag 放宽 `v?` 读全 41 个 stable · **canary 同 id、被识别成 stable，一键用 OneClickGate 挡住**，canary 轨未跟踪 · changelog 结构化（说明段被丢） · 一键端到端 ✓ 两轮（不运行 / 运行中：Squirrel 同时停放了同版本 3.4.1，ShipIt 在重启后换包，结果正确） · 2026-10-22
- [x] [**Swift Quit**](onebadidea-Swift-Quit.md) · `onebadidea.Swift-Quit` — G (one-click universal zip) · 无自更新器 · 真包 1.3/1.4/1.5 channel-verify ✓（1.3、1.4 → 1.5，1.5 up to date） · 1.3/1.4 是 ad-hoc，一键被 Team 闸拒（手动换一次） · LoginItem 是启动即退的 launcher · changelog 结构化 ✓ · 一键端到端 ✓（不运行；1.4 ad-hoc 真机被拒、Developer ID 换包真机过；运行中轮未跑：要辅助功能授权且会退出别的 app） · 2026-10-22
- [x] [**DiffusionBee**](com-diffusionbee-diffusionbee.md) · `com.diffusionbee.diffusionbee` — G (one-click arm64 dmg) · 自带检查只弹框开官网（端点冻结在 1.7.4） · 真包 2.5.1/2.5.2/2.5.3 channel-verify ✓（2.5.1、2.5.2 → 2.5.3，2.5.3 up to date） · `weights` tag 是模型权重，不收 · 0.1.0–1.5.2 的 `com.linerai.liner` 不接（与 Liner.ai 同 id 同 Team） · 一键端到端 ✓ 两轮（不运行 / 运行中，Python 后端随重启退出） · changelog 结构化（厂商无小标题，子项被平铺） · 2026-10-22
- [x] [**Logseq**](com-logseq-logseq.md) · `com.logseq.logseq` — G (one-click arm64 dmg) · electron-updater（启动即下载、不自动装） · 真包 2.0.1/2.0.2 channel-verify ✓（2.0.1 → 2.0.2、2.0.2 up to date） · nightly 同 plist、不门控（自带更新器同样回 stable） · 0.10.x 的 `com.electron.logseq` 是文件图谱版（现 Logseq OG），有意不迁移 · 一键端到端 ✓ 两轮（运行中直接用了 electron-updater 停放的 zip，0 字节下载） · changelog 结构化（`Fixed issues` 编号列表被解析器丢掉） · 2026-10-22
- [x] [**Folo**](is-follow.md) · `is.follow` — G (one-click arm64 dmg；monorepo，锚定 `desktop/v` 与旧 `v` tag，不收 `mobile/`) · electron-updater custom provider + Squirrel 暂存 · 真包 1.15.0/1.16.0 channel-verify ✓ · Follow 时期 `-beta.N` 副本判 `.beta`，只检测的 `.beta` rule 给最新稳定版（真包 0.3.4-beta.1 ✓） · 一键端到端 ✓ 两轮（运行中自己已暂存同版本时让路，`duo restart` 由 ShipIt 装上） · changelog 结构化（三节标题保留） · 2026-10-22
- [x] [**Whispering**](com-bradenwong-whispering.md) · `com.bradenwong.whispering` — G (one-click arm64 dmg) · Tauri updater（点了才下载、不停放） · 真包 7.7.1/7.9.0/7.10.0/7.11.0 channel-verify ✓（→ 7.11.0，7.11.0 up to date） · 4.0.0–4.7.2 ad-hoc 一键被拒 · 一键端到端 ✓ 两轮（不运行 / 运行中） · changelog 结构化（标题保留，纯段落小节不显示） · 2026-10-22
- [x] [**Sentinel**](com-alienator88-Sentinel.md) · `com.alienator88.Sentinel` — G (one-click universal zip) · AlinFoundation 自研更新器（点 Update 才下载、下完立即换包，不停放） · 真包 3.1.3/3.1.4 channel-verify ✓（3.1.3 → 3.1.4、3.1.4 up to date） · 1.0–1.4 的 `com.alienator88.sentinel`（ad-hoc）只检测 · changelog 结构化（单个 What's New 不显示；条目带 `[x]` 前缀） · 一键端到端 ✓ 两轮（不运行 / 运行中） · 2026-10-22
- [x] [**MacsyZones**](MeowingCat-MacsyZones.md) · `MeowingCat.MacsyZones` — G (one-click universal zip) · 自研更新器（每次启动查 `/releases/latest`，有新版就自己下载换包重启，不停放） · 真包 3.1/3.1.1 channel-verify ✓（3.1 → 3.1.1、3.1.1 up to date），v1.1–v3.1.1 同 Team · 一键端到端 ✓ 两轮（不运行 / 运行中） · changelog 结构化但累积式正文被压平（3.1.1 显示 18 条，只有 1 条是本版） · 2026-10-22
- [x] [**FSNotes**](co-fluder-FSNotes.md) · `co.fluder.FSNotes` — G (one-click universal zip) · 无自更新器 · MAS 同 id（`isMASApp` 跳过） · 真包 7.3.4/7.3.5/7.3.6 channel-verify ✓（7.3.5 → 7.3.6、7.3.6 up to date） · tag/资产名 `v?` 两种方案都读 · 一键端到端 ✓ 两轮（不运行 / 运行中） · changelog 结构化 ✓（`###` 小节保留，末尾有序列表/段落丢） · 2026-10-22
- [x] [**PicGo**](com-molunerfinn-picgo.md) · `com.molunerfinn.picgo` — G (one-click arm64 dmg) · 自研更新检查（只弹框开网页，不下载） · 真包 3.0.2/3.0.3 channel-verify ✓ · beta 副本（同 id，`-beta.N`）判 `.beta`，只检测的 `.beta` rule 给最新稳定版（真包 2.4.0-beta.10 channel-verify ✓） · 2.4.1 及更早无 Team，一键被拒 · 一键端到端 ✓ 两轮（运行中：它自己的新版对话框开着时 `duo restart` 退不掉，点掉后正常） · changelog 结构化 ✓（中英两遍标题） · 2026-10-22
- [x] [**SmoothCSV**](com-smoothcsv-desktop.md) · `com.smoothcsv.desktop` — G (one-click universal dmg) · Tauri updater（读同一个 `/releases/latest`，下载留在内存） · 真包 3.25.1/3.26.0 channel-verify ✓（3.25.1 → 3.26.0、3.26.0 up to date） · 3.0.0 前的 beta 副本由 `.beta` 规则仅检测 · 0.1.0 alpha（`com.smoothcsv`、无签名）不收 · changelog 结构化（Improvements / Bug Fixes），New Features 小节被解析器丢掉 · 一键端到端 ✓ 两轮（不运行 / 运行中；Tauri 内存里旧版的降级场景未造） · 2026-10-22
- [x] [**Itsytv**](com-itsytv-app.md) · `com.itsytv.app` — G (one-click universal dmg) · 旧版自带检查只提示、开浏览器，不下载 · 真包 1.4.1/1.6.1/1.6.2 channel-verify ✓（1.4.1、1.6.1 → 1.6.2，1.6.2 up to date） · 1.0.0/1.0.3/1.1.0/1.2.1 是另一个 Team，一键被 Team 闸拒 · MAS 版同 id，归 MAS 源 · changelog 结构化 ✓（无小标题） · 一键端到端 ✓ 不运行一轮（运行中一轮未跑：启动会弹本地网络授权框） · 2026-10-22
- [x] [**Simple Comic**](com-ToWatchList-SimpleComic.md) · `com.ToWatchList.SimpleComic` — G (one-click universal zip) · 无自更新器 · tag `App-Store-<v>`（`1.9.1` 无前缀，同一产品） · 资产名换过四种，pattern 全收 · 真包 1.9.8/1.9.9 channel-verify ✓（1.9.8 → 1.9.9、1.9.9 up to date） · MAS 副本同 id，归 MAS 源 · changelog 结构化 ✓（What's Changed 列表，无厂商分节） · 一键端到端 ✓ 两轮（不运行 / 运行中） · 2026-10-22
- [x] [**Headroom**](com-extraheadroom-headroom.md) · `com.extraheadroom.headroom` — G (one-click universal dmg) · Tauri updater（读同一个 `/releases/latest`，原地静默换包） · 真包 0.9.45/0.9.46 channel-verify ✓ · beta（`-rc.N`，同 id）未接，需引擎改动 · 一键端到端 ✓ 两轮（未启用客户端时启动前后 `~/.claude`、shell 配置都没变） · changelog 结构化（一句话正文，1 条） · 2026-10-22
- [x] [**Phosphene**](glass-kagerou-phosphene.md) · `glass.kagerou.phosphene` — G (one-click universal dmg) · 自带更新器 Tiptoe + mxcl/AppUpdater（默认自动下载、空闲时换包；运行中换包后旧进程可能再装一遍它握着的版本） · 真包 1.11.1/1.11.2 channel-verify ✓（1.11.1、1.0 → 1.11.2，1.11.2 up to date） · 一键端到端 ✓ 两轮（墙纸未被改；换包前已运行的墙纸扩展换包后仍跑旧代码，见审计） · changelog 结构化 ✓ · 2026-10-22
- [x] [**Itsypad**](com-nickustinov-itsypad.md) · `com.nickustinov.itsypad` — G (one-click universal dmg) · 旧版自带检查只提示、开浏览器，不下载 · 真包 1.0.1/1.6.0/1.17.0/1.18.0 channel-verify ✓（1.0.1、1.6.0、1.17.0 → 1.18.0，1.18.0 up to date） · 1.0.1 是另一个 Team，一键被 Team 闸拒 · MAS 版同 id，归 MAS 源 · changelog 结构化 ✓（多小标题时保留） · 一键端到端 ✓ 不运行（含小写 `itsypad.app` 1.6.0）；运行中一轮未跑：启动会把剪贴板同步进 iCloud · 2026-10-22
- [x] [**Claudoscope**](com-claudoscope-app.md) · `com.claudoscope.app` — G (one-click universal dmg) · 自研更新器（点击才下载、换包，不暂存） · 真包 1.3.0/1.4.0 channel-verify ✓（1.3.0 → 1.4.0、1.4.0 up to date） · v0.3.0/v0.3.1 包里写 1.0.0、v0.3.6 写 0.3.5，都照常推 1.4.0 · 一键端到端 ✓ 两轮（不运行 / 运行中；启动前后 `~/.claude` 未被改） · changelog 结构化 ✓（标题前的说明段落不显示） · 2026-10-22
- [x] [**SwiftPlantUML**](us-eidinger-SwiftPlantUML.md) · `us.eidinger.SwiftPlantUML` — G (one-click universal zip) · 无自更新器（「Release Notes」菜单只开网页） · Xcode Source Editor + Finder Action 扩展、XPC service 都按需起，不加 gate · 真包 1.0/1.5.1/1.6.0 channel-verify ✓（→ 1.6.0，1.6.0 up to date） · changelog 结构化 ✓（`Features` 保留） · 一键端到端 ✓ 两轮（换包后扩展自动登记到新版；已启用扩展那一种未测） · 2026-10-22
- [x] [**Bdash**](io-bdash.md) · `io.bdash` — G (one-click universal dmg) · 无自更新器（菜单「Check for Updates...」只提示并开网页；包里的 `app-update.yml` 是 electron-builder 残留，没有 electron-updater） · 真包 1.17.1/1.35.3/1.35.4 channel-verify ✓（1.17.1、1.35.3 → 1.35.4，1.35.4 up to date） · 1.0.0–1.2.2 的无 `v` tag 同一产品，pattern 收 `^v?` · changelog 结构化 ✓（What's Changed 平铺、去掉署名） · 一键端到端 ✓ 两轮（不运行 / 运行中） · 2026-10-22
- [x] [**Readest**](com-bilingify-readest.md) · `com.bilingify.readest` — G (one-click universal dmg) · Tauri updater（问过用户才下、内存里下完就地换包，不停放） · 真包 0.12.12/0.12.16 channel-verify ✓（0.12.12 → 0.12.16、0.12.16 up to date） · **nightly 只检测不推**（同 id，版本 `<base>-<YYYYMMDDHH>`，`OneClickGate` 按版本形状挡一键） · 一键端到端 ✓ 两轮（不运行 / 运行中） · changelog 结构化 ✓（Release Highlights / What's Changed） · 2026-10-22
- [x] [**massCode**](io-masscode-app.md) · `io.masscode.app` — G (one-click arm64 dmg，一键门只放 5.x/6.x：v6 读不了 v4 及更早的库) · electron-updater（provider github，同大版本自动下载、退出即装） · 真包 6.2.1/6.3.1 channel-verify ✓（6.2.1 → 6.3.1、6.3.1 up to date） · 旧 `-beta.N` 副本读成 beta，只检测的 `.beta` rule 给最新稳定版（真包 4.0.0-beta.2 ✓） · changelog 结构化（纯段落的功能节被丢） · 一键端到端 ✓ 两轮（运行中自己已暂存同版本时让路，`duo restart` 由 ShipIt 装上） · 2026-10-22
- [x] [**Adrafinil**](glass-kagerou-adrafinil.md) · `glass.kagerou.adrafinil` — G (one-click arm64 dmg) · 自带更新器 Tiptoe + mxcl/AppUpdater（1.6.0 起，默认空闲且无 agent 被保持唤醒时换包） · 内含用户 LaunchAgent + root LaunchDaemon（SMAppService，setup 时注册；1.1 起换包后空闲时自行换成新二进制，不加闸） · 真包 1.0/1.9/1.13.0/1.13.1 channel-verify ✓（1.13.0、1.9、1.0 → 1.13.1，1.13.1 up to date） · 一键端到端 ✓ 不运行 + 运行中（跳过 setup、没注册服务）；注册了 root helper 的那一轮未跑 · changelog 结构化 ✓ · 2026-10-22
- [x] [**Deadbolt**](org-alichtman-deadbolt.md) · `org.alichtman.deadbolt` — G (one-click arm64 dmg) · Electron，自更新没启用（`autoUpdater` 注释掉、无 `latest-mac.yml`） · 真包 2.1.0/0.1.0/2.1.1 channel-verify ✓（2.1.0、0.1.0 → 2.1.1，2.1.1 up to date） · 2.1.1 是第一个 Developer ID 版：2.1.0 ad-hoc、1.0.0 未签名，这些副本 Team 闸拒；0.1.0 同 Team · changelog 结构化 ✓（What's Changed 条目） · 一键端到端 ✓ 不运行（2.1.0 ad-hoc 被 Team 闸拒、同 Team 的 0.1.0 一键到 2.1.1） · 2026-10-22
- [ ] [**Kap**](com-wulkano-kap.md) · `com.wulkano.kap` — G (one-click arm64 dmg) · electron-updater（provider github，启动+每小时查、自动下载、退出即装） · 真包 3.5.5/3.6.0 channel-verify ✓（3.5.5 → 3.6.0、3.6.0 up to date） · **发版停滞**（最后 release 2022-10-27） · `com.wulkano.kap-beta`（Kap Beta，2019 年停发）未接 · 一键端到端 ✓（2026-10-26，未运行/运行中两轮；运行中一轮 Kap 自己已暂存 3.6.0，duo 跳过） · changelog 结构化 ✓（1 条，正文无标题） · 2026-10-26
- [ ] [**AltTab**](com-lwouis-alt-tab-macos.md) · `com.lwouis.alt-tab-macos` — G (one-click universal zip) · Sparkle 2，11.0.0 起 feed 在代码里设（无 `SUFeedURL`），≤10.12.0 的副本仍声明 feed、由通用 Sparkle 源回答 · 不加 `sparkleFeeds` 补位：appcast 与 GitHub 同版本同资产，补位只会把 changelog 变成网页 · 真包 11.10.0/11.10.1 channel-verify ✓（11.10.0 → 11.10.1，11.10.1 up to date） · changelog 结构化 ✓（11.x）；≤10.12.0 是网页 · 一键端到端 ✓（2026-10-26，未运行/运行中两轮） · 2026-10-26
- [ ] [**Joplin**](net-cozic-joplin-desktop.md) · `net.cozic.joplin-desktop` — G (one-click arm64 dmg) · 自带检查只提示、开浏览器下载（electron-updater 在 Mac 上被它自己关掉） · 真包 3.7.18/3.7.21 channel-verify ✓（3.7.18 → 3.7.21、3.7.21 up to date） · **预发布同 id 未接**（设置 `autoUpdate.includePreReleases`，需 ChannelBinding） · 一键端到端 ✓（2026-10-26，未运行/运行中两轮；运行中一轮被 Joplin 自己的更新提示框挡住退出，duo 不动它） · changelog 结构化 ✓（正文无标题；跨小版本只见最新稳定版正文） · 2026-10-26
- [ ] [**Mockoon**](com-mockoon-app.md) · `com.mockoon.app` — G (one-click universal dmg) · 自研更新检查，macOS 上只打开下载页（`app-update.yml` 没人用） · monorepo，只有桌面 app 建 GitHub release · 真包 9.8.0/9.9.0 channel-verify ✓（9.8.0 → 9.9.0、9.9.0 up to date） · 一键端到端 ✓（2026-10-26，未运行/运行中两轮） · **changelog 不结构化**（release 正文只有一条官网链接；官网有逐版 Markdown，待 ChangelogRecipe） · 2026-10-26
- [ ] [**Porting Kit**](com-paulthetall-portingkit.md) · `com.paulthetall.portingkit` — G (one-click arm64 dmg) · electron-updater（默认读本仓库，偏好 `experimentalFeatures` 开时读 `porting-kit-releases-dev`） · 真包 4.1.6/6.5.0/6.7.0 channel-verify ✓（4.1.6、6.5.0 → 6.7.0，6.7.0 up to date） · **实验轨只按 stable 检测**（同 id，偏好切仓库，需 `ChannelBinding`） · 一键端到端：未运行一轮 ✓（2026-10-26），运行中一轮没做（上一版 6.6.3 在 macOS 27.2 上启动即崩） · changelog 结构化 ✓（recipe 读 release 资产 `changelog.html`） · 2026-10-26
- [ ] [**FlowVision**](netdcy-FlowVision.md) · `netdcy.FlowVision` — G (one-click universal zip，Xcode 16 / Xcode 26 两种构建各装各的，按可执行文件标记分) · 无自带更新器 · 真包 1.7.5/1.7.6 两种构建 + 1.7.2/1.6.7/1.3.1/1.0.2 channel-verify ✓ · 1.3.1 及更早 ad-hoc，Team 闸拒一键 · changelog 结构化 ✓ · 一键端到端：两种构建的未运行一轮 ✓（2026-10-26），运行中一轮被系统网络卷权限框挡住，待用户 · 2026-10-26
- [ ] [**Ferdium**](org-ferdium-ferdium-app.md) · `org.ferdium.ferdium-app` — G (one-click arm64 dmg) · electron-updater（provider github，自动下载到 `ferdium-updater/pending`，用户点安装才装） · 真包 7.2.2/7.2.3 channel-verify ✓（7.2.2 → 7.2.3、7.2.3 up to date） · **nightly 只检测不推**（同 id，`-nightly.N` 读成 stable，`OneClickGate` 按版本形状挡一键） · 旧 `-beta.N` 副本读成 beta，只检测的 `.beta` rule 给最新稳定版（真包 6.4.1-beta.2 ✓） · 一键端到端 ✓（2026-10-26，未运行/运行中两轮；运行中一轮 `local stash hit`） · changelog 结构化（`⚠️ Breaking Changes` 标题被丢、两级标题压成一级） · 2026-10-26
- [ ] [**ResponsivelyApp**](app-responsively.md) · `app.responsively` — G (one-click arm64 dmg) · electron-updater（provider github，自动下载、退出即装） · 真包 1.17.1/1.18.0/0.19.1 channel-verify ✓（1.17.1、0.19.1 → 1.18.0，1.18.0 up to date） · **beta 同 id**（`-beta.N`，`.beta` rule 读列表、正式版和 beta 都收，真包 2.0.0-beta.0 ✓） · 一键端到端 ✓（2026-10-26，未运行/运行中两轮；运行中一轮 duo 让路给它自己已暂存的 1.18.0） · changelog 结构化 ✓（What's Changed 条目） · 2026-10-26
- [ ] [**AppFlowy**](com-appflowy-appflowy-flutter.md) · `com.appflowy.appflowy.flutter` — G (one-click arm64 dmg) · 0.14.10 起无 Sparkle，问 Cloud 服务器后让用户自己下安装包，不就地换包；0.14.8 及更早带 Sparkle（feed 写在代码里、只在用户点时查，0.14.11 没发 appcast，现 404） · 真包 0.13.2/0.14.10/0.14.11 channel-verify ✓（0.13.2、0.14.10 → 0.14.11，0.14.11 up to date） · 旧 id `com.appflowy.macos`（≤0.1.6）与 0.2.x 是 ad-hoc：前者不接，后者一键被 Team 闸拒 · 自托管旧服务器不感知（厂商自己会暂停） · changelog 结构化 ✓（4 节 12 条） · 一键端到端 ✓（2026-10-26，未运行/运行中两轮） · 2026-10-26
- [ ] [**Textream**](dev-fka-textream.md) · `dev.fka.textream` — G (one-click universal dmg `Textream.dmg`，同 id 的 `-macos15` 构建副本也换成它) · 自带检查只打开 release 页 · 真包 1.7.0/1.7.1 channel-verify ✓（1.7.0 → 1.7.1，1.7.1 两种构建 up to date） · 1.6.3 及更早 ad-hoc，Team 闸拒 · 商店版同 id、不走 GitHub · changelog 结构化 ✓（分节保留） · 一键端到端 ✓（2026-10-26，未运行/运行中两轮；运行中一轮被 Textream 自己的更新提示框挡住退出，duo 不动它）· 两种构建一律装 `Textream.dmg`（用户定，同官方 cask） · 2026-10-26
- [ ] [**Tad**](com-antonycourtney-tad.md) · `com.antonycourtney.tad` — G (one-click arm64 dmg) · electron-updater 4.6.5（provider github，只在菜单里手动检查、问过才下，下完即退出换包；`latest-mac.yml` 只列 x86_64 包） · 真包 0.13.0/0.14.0 channel-verify ✓（0.13.0、0.11.0 → 0.14.0，0.14.0 up to date） · 同 id 同 Team 回到 0.6.4 · 最新 release 2024-06-21 · 一键端到端 ✓（2026-10-26，未运行/运行中两轮） · changelog 结构化 ✓（What's Changed 条目） · 2026-10-26
- [ ] [**Standard Notes**](org-standardnotes-standardnotes.md) · `org.standardnotes.standardnotes` — G (one-click arm64 dmg) · electron-updater（github provider，读同一个 `/releases/latest`；自动下载、退出时 ShipIt 换包） · monorepo，CI 把每个桌面构建发成 prerelease、厂商手动转正，`/releases/latest` 落在桌面版 · 真包 3.202.7/3.202.10 channel-verify ✓（3.202.7 → 3.202.10、3.202.10 up to date） · 2020–2022 年的 `-beta.N` 副本读成 beta，只检测的 `.beta` rule 给最新正式版（真包 3.15.0-beta.4 ✓） · 一键端到端 ✓（2026-10-26，未运行/运行中两轮；运行中一轮 duo 让路给它自己已暂存的 3.202.10） · changelog 结构化 ✓（Bug Fixes / Desktop Changes；没转正的 prerelease 的说明不进历史） · 2026-10-26
- [ ] [**Mailspring**](com-mailspring-mailspring.md) · `com.mailspring.mailspring` — G (one-click arm64 zip；x86_64 `Mailspring.zip` 同 id，按架构分包) · Electron 自带 autoUpdater（Squirrel.Mac，updates.getmailspring.com 下发的就是同一个 GitHub 资产，自动下载、ShipIt 换包） · `mailsync` 是子进程，父进程断开 30 s 内自退 · 真包 1.26.1/1.26.2 channel-verify ✓（1.26.1 → 1.26.2，1.26.2 up to date） · Team 1.0.12 起没换 · changelog 结构化（5 条，正文前两段说明被丢） · 一键端到端 ✓（2026-10-26，未运行/运行中两轮；运行中一轮 ShipIt 已停放 1.26.2，duo 让路；Dock 没被改） · 2026-10-26
- [ ] [**SensibleSideButtons**](net-archagon-sensible-side-buttons.md) · `net.archagon.sensible-side-buttons` — G (one-click universal dmg) · 无自更新器 · 真包 1.0.6/1.0.7 channel-verify ✓（1.0.6 → 1.0.7，1.0.7 up to date；1.0.9 预发布副本 up to date） · 各版同 Team、DR 相同（辅助功能授权换包后保留，真机实测） · changelog 结构化 ✓（只有 1.0.7 有正文） · 一键端到端 ✓（2026-10-26，未运行/运行中两轮；运行中一轮带辅助功能授权，换包后授权保留） · 2026-10-26
- [ ] [**Heynote**](com-heynote-app.md) · `com.heynote.app` — G(stable/beta，两轨一键 universal dmg；beta rule 同 Zettlr 也收 stable tag，channel proof 锚请求) · electron-updater（provider github，默认自动下载、退出即装） · 真包 2.9.0/2.9.1/2.9.0-beta.6/2.9.1-beta channel-verify ✓（2.9.0、2.9.0-beta.6 → 2.9.1，2.9.1 up to date） · 不带编号的 `-beta` 副本读成 stable（只在下个正式版前少提示） · 一键端到端 ✓（2026-10-26，未运行/运行中两轮；运行中一轮 duo 让路给它自己已暂存的 2.9.1，换完只剩 arm64） · changelog 结构化 ✓（What's Changed / Merged PRs） · 2026-10-26
- [ ] [**Equinox**](com-rlxone-equinox.md) · `com.rlxone.equinox` — G (one-click universal dmg) · 无自更新器 · Mac App Store 版同 id（商店副本不走 GitHub rule） · 真包 4.0/6.0/7.0 channel-verify ✓（4.0、6.0 → 7.0，7.0 up to date） · 5.0 及更早是 ad-hoc，一键被 Team 闸拒（手动换一次） · changelog 结构化 ✓ · 一键端到端 ✓（2026-10-26，未运行/运行中两轮） · 2026-10-26
- [ ] [**Witsy**](com-nabocorp-witsy.md) · `com.nabocorp.witsy` — G (one-click arm64 dmg) · Squirrel.Mac + update.electronjs.org，已发布版本指向旧仓库名 `nbonamy/witsy`，404，不再自更新 · 真包 3.5.1/3.5.2 channel-verify ✓（3.5.1 → 3.5.2，3.5.2 up to date）· `2.0.0-beta1` 副本由只检测的 `.beta` rule 给最新稳定版 · changelog 结构化 ✓（CHANGELOG.md recipe，分节保留）· 一键端到端 ✓（2026-10-26，未运行/运行中两轮；运行中一轮 `duo restart` 退不掉它——默认 keepRunning 拒绝退出、SIGTERM 也忽略，提示「likely a save prompt」对它不准） · 2026-10-26
- [ ] [**TimeScribe**](de-amplussoftware-timescribe.md) · `de.amplussoftware.timescribe` — G (one-click arm64 dmg) · NativePHP（Electron）· electron-updater（provider github，自动下载、退出即装，无窗口时 5 分钟内自己 quitAndInstall） · 真包 1.17.0/1.17.1 channel-verify ✓（1.17.0 → 1.17.1、1.17.1 up to date） · 2025-05 的 `-beta.N` 副本读成 beta，只检测的 `.beta` rule 给最新稳定版（真包 1.2.0-beta.3 ✓） · changelog 结构化 ✓（多分类正文保留标题） · 一键端到端 ✓（2026-10-26，未运行/运行中两轮；运行中一轮 duo 让路给它自己已暂存的 1.17.1）· 每次启动留下孤儿 PHP 进程（127.0.0.1:8100，退出和更新后都在） · 2026-10-26
- [ ] [**DHS**](com-objective-see-DHS.md) · `com.objective-see.DHS` — G (one-click universal zip) · 无自更新器（不读 products.json，官网 JSON 停在 1.4.1，产品页链 GitHub 1.6.0） · 真包 1.4.1/1.5.0/1.5.1/1.6.0 channel-verify ✓（旧三版 → 1.6.0，1.6.0 up to date），四版同 Team · 资产名 1.5.x 下划线、1.6.0 点分，pattern 两种都收 · changelog 结构化 ✓（2 条，无小标题） · 一键端到端 ✓（2026-10-26，未运行/运行中两轮） · 2026-10-26
- [ ] [**KextViewr**](com-objective-see-KextViewr.md) · `com.objective-see.KextViewr` — G (one-click universal zip) · 无自更新器（不读 products.json；官网 JSON 和产品页都是 2.0.0，与 GitHub 一致） · 真包 1.1.0/2.0.0 channel-verify ✓（1.1.0 → 2.0.0，2.0.0 up to date），两版同 Team · 1.1.0 是产品页给旧 macOS 的「Older Version」（bitbucket，x86_64、10.7），不另开轨 · changelog 结构化 ✓（2 条，无小标题） · 一键端到端：未运行一轮 ✓（2026-10-26），运行中一轮没做（1.1.0 只有 x86_64 要 Rosetta，启动调 VirusTotal，待 owner） · 2026-10-26
- [ ] [**Museeks**](io-museeks-app.md) · `io.museeks.app` — G (one-click dmg，Electron 副本 ≤0.13.1 被 gate 挡) · 真包 0.23.4 / 0.23.3 核对 ✓ · 一键端到端 ✓（2026-10-26，未运行/运行中两轮），默认打开方式没变 · changelog ✓（结构化，无标题） · 旧 id `Museeks`（0.20.0–0.21.1）经 `BundleIDMigration` 检测和一键（真机 0.21.1 → 0.23.4 ✓） · 2026-10-26
- [ ] [**KeeWeb**](net-antelle-keeweb.md) · `net.antelle.keeweb` — G (one-click arm64 dmg；没有 universal，x64 副本也换成 arm64) · 自研更新器（读 app.keeweb.info/update.json，自动下 dmg 到 `$TMPDIR/KeeWeb/`，用户点「Restart and update」才换包） · 最后稳定版 1.18.7 是 2021-07-18，2026 年的 prerelease 没有 Mac 包 · 真包 1.18.6/1.18.7/1.14.2 channel-verify ✓（1.18.6、1.14.2 → 1.18.7，1.18.7 up to date） · Team 3LE7JZ657W 一直没换 · native-messaging host 由浏览器拉起、KeeWeb 退出即退出，路径在 bundle 内 · 一键端到端 ✓（2026-10-26，未运行/运行中两轮，用户所有的 bundle；root 拥有的没测） · changelog 结构化（正文无标题，捐款行混进条目） · 2026-10-26
- [ ] [**Lunatask**](com-mikekreeki-tasks.md) · `com.mikekreeki.tasks` — G (one-click universal dmg) · electron-updater（provider github，`autoDownload` 关，问过用户才下、下完 quitAndInstall） · App Store id1583719331 同 id（Mac 构建 2.1.x + iPad 构建 2.36.x，商店副本不走 GitHub rule） · 真包 1.5.0/2.1.28/2.1.29 channel-verify ✓（1.5.0、2.1.28 → 2.1.29，2.1.29 up to date） · v0.4.0 起同 Team · changelog 不结构化（release 正文只有官网链接） · 一键端到端 ✓（2026-10-26，未运行/运行中两轮；运行中一轮它自己的更新对话框挡住退出，`duo restart` 让路） · 2026-10-26
- [ ] [**Rambox**](com-rambox.md) · `com.rambox` — G (one-click universal dmg，跟随厂商读 `/releases/latest`＝2.7.2，3.x 被厂商压着) · electron-updater（同大版本自动下载、退出即装；3.x 只提示不下载） · 真包 2.7.2/3.1.2 channel-verify ✓（都读到 2.7.2、up to date） · **2.x 不一键到 3.x**（3.0 登录单向迁移账号，`OneClickGate` 按副本与报价包名的大版本挡） · changelog 结构化 ✓（Fixes） · 一键端到端：未运行一轮 ✓（2026-10-26；3.1.2 副本读 latest 2.7.2、不降级），运行中一轮 ✓（自己的更新器已暂存 2.7.2，duo 让路；启动会自己加登录项）；2→3 的门真机没走，只有测试 · 2026-10-26
- [x] [**Rclone UI**](com-rclone-ui.md) · `com.rclone.ui` — G (one-click arm64 dmg) · Tauri updater（启动时问、不停放） · 真包 3.7.4/3.7.5 channel-verify ✓ · 0.9.x/1.x `com.stray.app` 走 BundleIDMigration（isRewrite，一键先确认：1.x 的配置和 license 留在旧目录） · 一键端到端 ✓ 两轮（不运行 / 运行中；运行中重启后 rclone 守护进程变孤儿，要点一次 Close Rclone，上游修复 rclone/rclone-ui#253）· 1.9.3 → 3.7.5 一键 ✓ · changelog 结构化（厂商正文多为模板句） · 2026-10-28
- [ ] [**Requestly**](io-requestly-beta.md) · `io.requestly.beta` — G (one-click arm64 dmg) · electron-updater（provider github，`releaseType: release`，`updaterCacheDirName: requestly-updater`）· **repo 改过名**：GitHub 现名 `requestly/http-interceptor-desktop-app`，rule 用新名（旧 slug 会报 `staleSlug`、丢 Authorization 头），厂商 `app-update.yml` 里仍是旧的 · **id 里的 `.beta` 不是通道**（厂商只有一条正式轨）→ `ReleaseChannel` step 0.997 例外，否则 stable rule 拒绝 beta 副本、`.beta` rule 又欠 channel proof · 真包 26.6.26 / 26.6.29 同 id 同 Team 核对 ✓ · 一键端到端 ✓（2026-10-30，vmpal VM，未运行/运行中两轮 + `duo restart` 换 pid）· **changelog 结构化 ✓**（`.gitHubReleases`：GitHub 自动生成的 `## What's Changed`，去掉 `by @author in URL`；稀疏是厂商写法）· 代理与 hosts 未动 · 2026-10-30
- [ ] [**Reqable**](com-reqable-macosx.md) · `com.reqable.macosx` — G (one-click arm64 dmg) · **Sparkle 但没有 `SUFeedURL`**（feed 由运行时传入，静态读不到），也没有 `app-update.yml`；自带的 smart-appcast 路径（`api.reqable.com/version/smart-appcast`）实测 404、`reqable.com` 反爬 567，故走 GitHub · tag 是裸 `3.3.9`（`v` 只在 release 名里），`CFBundleVersion` 是 build 号 `229` · **会出现只有 Windows 的 release**（3.3.8 无 macOS 资产），靠 GitHub 源最多跳过 5 个 release 的规则兜住 · 真包 3.3.7 / 3.3.9 同 Team 核对 ✓ · 一键端到端 ✓（2026-10-30，vmpal VM，未运行/运行中两轮 + `duo restart` 换 pid）· **启动不改系统代理、不装根证书**（只监听 `*:9000` 与 `127.0.0.1:9016`，普通用户）· **changelog 结构化 ✓**（`.gitHubReleases` + `skipSections` 去掉 windows/linux/android-ios；只有 Windows 的 release 解析为空、不显示）· 2026-10-30
- [ ] [**FlyEnv**](phpstudy-xpfme-com.md) · `phpstudy.xpfme.com` — G (one-click arm64 zip) · electron-updater（provider github，`repo: xpf0000/FlyEnv`，`updaterCacheDirName: flyenv-updater`）· 前身 PhpWebStudy，id 沿用 `phpstudy.xpfme.com` · 每个 release 20 个资产，钉 `-arm64-mac.zip`（app 自己的 updater 与 cask 都取这份，另有 dmg/deb/rpm/windows）· tag `v4.20.2`，release 名带冒号说明，pattern 必须整串锚 · 真包 4.20.1 / 4.20.2 同 Team 核对 ✓ · 一键端到端 ✓（2026-10-30，vmpal VM，未运行/运行中两轮）· 启动不改 hosts、无 LaunchDaemon · **changelog 结构化 ✓**（`.gitHubReleases`，14 条；一份文档写全平台，Windows-only 条目会一起显示）· ⚠️ 运行中换包后 `duo restart` 退出但不换 pid（刚启动时正常；协作式退出没落地，`kill -TERM` 仍有效），根因待查 · 2026-10-30
- [x] [**LosslessCut**](no-mifi-losslesscut-mac.md) · `no.mifi.losslesscut-mac` — G (one-click arm64 dmg) · 包内有 `app-update.yml`（provider github）和 Squirrel 骨架，但 `app.asar` 不调用任何 updater，cask 也非 auto_updates · **prerelease 与正式版同名同形**（v3.70.0 标 prerelease、资产同名、包内版本纯数字），副本按 stable 读、只拿毕业版（3.70.0 → 3.70.2），不降级；没有 beta rule · 真包 3.70.0 / 3.70.2 同 id 同 Team 核对 ✓ · 一键端到端 ✓（2026-11-01，vmpal VM，未运行/运行中两轮 + `duo restart` 换 pid）· **changelog 结构化 ✓**（release 正文 5 条无标题）· App Store 同 id 1.14（商店副本走商店）· 2026-11-01
- [x] [**Super Productivity**](com-super-productivity-app.md) · `com.super-productivity.app` — G (one-click arm64 dmg) · 自更新器读 api.github.com 的 releases/latest 后 `autoUpdater.quitAndInstall()`，cask `auto_updates true` · prerelease tag 带 `-rc.N`/`-RC.N`，包内版本也带后缀；**pattern 必须整串锚**（默认 pattern 会从 v18.0.0-rc.0 读出 18.0.0）· 真包 18.0.0-rc.0 / 19.3.1 同 Team 核对 ✓ · 一键端到端 ✓（2026-11-01，vmpal VM，未运行/运行中两轮 + `duo restart` 换 pid 90562→90712）· **changelog 结构化 ✓**（Improvements/Fixes/Desktop fixes，Contributors 跳过）· App Store 同 id（商店副本走商店）· 2026-11-01
- [x] [**ActivityWatch**](net-activitywatch-ActivityWatch.md) · `net.activitywatch.ActivityWatch` — G (one-click classic arm64 dmg；Tauri 版只检测) · **一个 release 里两个产品共用 id/版本/Team**：classic（cask 装的那份，`aw-qt`）与 Tauri 重写版（`aw-tauri`，发布说明标 experimental）· 用 `installedExecutableMarker: "tauri"` 分版，Tauri rule 无 install spec → route `manual`（VM 实测）· **不给 classic 加 executable gate**：classic 的 `CFBundleExecutable` 是 `MacOS/aw-qt`（路径），marker 闸会 fail closed 把一键全挡掉（实测 route manual）· 真包 0.14.0b8 / 0.14.1 两个 edition 同 Team 核对 ✓ · 一键端到端 ✓（2026-11-01，vmpal VM，classic 未运行/运行中两轮 + `duo restart` 换 pid 89735→89812）· **changelog 结构化 ✓**（skipSections 去掉下载表/贡献者，保留 📦/✨/🐛 标题）· 2026-11-01
- [x] [**Clash Party**](party-mihomo-app.md) · `party.mihomo.app` — G（正式版 arm64 PKG） · 2026-12-12
- [x] [**GitUp**](co-gitup-mac.md) · `co.gitup.mac` — G (one-click universal zip) · Sparkle 2 但**没有 `SUFeedURL`**，feed 由代码拼 `…/appcasts/<track>/appcast.xml`（stable/continuous 两个文件），未登记 → 走 GitHub · **continuous 构建的 tag 是 build 号**（b1059）且包内版本是下一版（1.6.0）：stable pattern 不收，1.6.0 副本读成 stable-ahead、不降级 · 真包 1.5.0/1058 与 b1059/1.6.0 同 Team 核对 ✓ · 一键端到端 ✓（2026-11-01，vmpal VM，未运行/运行中两轮 + `duo restart` 换 pid）· **changelog 结构化 ✓**（PR 列表去掉 `by @user in URL`）· 2026-11-01
- [x] [**muCommander**](com-mucommander-muCommander.md) · `com.mucommander.muCommander` — G (one-click arm64 dmg，带许可协议，引擎答 `yes`) · 自研检查只开浏览器 · tag `X.Y.Z-N`，包内版本无 `-N` · noarch 版同 id、无签名 → `OneClickGate` 挡一键 · ≤1.3.0 Team 不同 · 真包 1.3.0/1.4.0/1.6.1/1.6.2(+noarch) channel-verify ✓ · changelog 结构化 ✓（无标题）· 一键端到端 ✓（2026-11-11，本机 1.6.1→1.6.2，未运行一轮） · 2026-11-11
- [x] [**TextMate**](com-macromates-TextMate.md) · `com.macromates.TextMate` — G C (one-click universal `.tbz`, `.tarGz`) · 自研更新器读 `api.textmate.org/releases/<channel>`，`url` 302 到同一个 GitHub 资产、签名是厂商自有 DSA → 走 GitHub · prerelease 与正式版同形，副本按 stable 读、只拿毕业版；2013–2018 的 alpha/beta/rc tag 未标 prerelease，锚定 pattern 排除 · beta 轨 ✓（`TextMateChannel` 读 `SoftwareUpdateChannel`，真机两态实测；今天两轨都答 2.0.23） · **changelog 结构化 ✓**（tag 上的 `Changes.md`，20 条）· 一键端到端 ✓（2026-11-11，本机 2.0.19→2.0.23，未运行一轮） · 2026-11-11
- [x] [**Maestro**](com-maestro-app.md) · `com.maestro.app` — G (one-click arm64 zip) · electron-updater（provider github，点了才下载、退出即装） · 真包 1.0.1/1.0.2 channel-verify ✓（1.0.1 → 1.0.2） · 0.8.0 及更早 ad-hoc，一键被拒 · **RC 同 id**：RC 轨 ✓（`MaestroChannel` 读 `enableBetaUpdates`，真机两态实测；取版本号最高的 release，与 app 自己一致） · 一键端到端 ✓（2026-11-11，本机 1.0.1→1.0.2；RC 轨 1.0.2→1.1.0-RC；未运行一轮；运行中一轮未做） · changelog 结构化 ✓（专用 `.maestroReleases`，Highlights 段落成条目，小标题保留） · 2026-11-11
- [x] [**Shotcut**](com-Meltytech-Shotcut.md) · `com.Meltytech.Shotcut` — G (one-click universal dmg) · 自带更新检查只读 `check.shotcut.org/version.json` 并打开网页（只通知） · **重打包换版本号**：tag `v26.9.27` 下另有 `shotcut-macos-26.9.28.dmg`（包内 26.9.28），报出版本读资产名（新字段 `assetVersionPattern`），26.9.27 → 26.9.28、26.9.28 up to date · 真包 24.04/25.08/26.8.1/26.9.27/26.9.28/26.10.30 同 id 同 Team Notarized · prerelease 同 id 无本地标记，beta rule 按精确 tag 的 `prerelease` 位证出（26.10.30 实测） · changelog 结构化 ✓（GitHub 正文 36 条，厂商没分节，`headings []`） · 一键端到端 ✓（2026-11-11，本机 26.9.27→26.9.28；beta 26.9.6→26.10.30；未运行一轮） · 2026-11-11
- [x] [**electerm**](org-electerm-electerm.md) · `org.electerm.electerm` — G · 5.10.0→5.11.8 一键 DMG ✓（停用/运行中）· 结构化日志（双语分节）✓ · 2026-11-16
- [x] [**Ftop**](dev-ftop-app.md) · `dev.ftop.app` — G · 正式版检测、安装包夜扫与结构化日志 · 2026-12-12
- [x] [**MangoDisk**](app-mangodisk-desktop.md) · `app.mangodisk.desktop` — G（正式版，通用 DMG，结构化日志）· 2026-12-10
- [x] [**Kazumi**](com-example-kazumi.md) · G C · Stable releases, opt-in digest verification and structured notes · 2026-12-13
- [x] [**oneAnime**](com-example-oneanime.md) · G C · Stable releases, opt-in digest verification and structured notes · 2026-12-13
- [x] [**Retty**](com-retty-app.md) · G · macOS arm64，摘要校验需手动开启，旧 ad-hoc 副本迁往签名版需手动安装一次 · 2026-12-18
- [x] [**AsterLink (文析助手)**](com-asterlink-app.md) · G C · GitHub releases, opt-in digest updates and structured notes · 2026-12-14
- [x] [**Breeze**](com-zephyr-breeze.md) · G C · GitHub releases, opt-in digest updates and structured notes · 2026-12-14
- [x] [**Cinetry**](com-gstory-cinetry.md) · G C · GitHub releases, opt-in digest updates and structured notes · 2026-12-14

## Changelog-only (detection via Sparkle or Homebrew)

- [x] [**Ghostty**](com-mitchellh-ghostty.md) · `com.mitchellh.ghostty` — C (two-stage), detection still unknown
- [x] [**AppCleaner**](net-freemacsoft-AppCleaner.md) · `net.freemacsoft.AppCleaner` — C + Sparkle · 真包 3.6.8/3.7 验证 ✓ · 3.7 要求 macOS 15.6 · changelog recipe ✓（21 条）· 一键未跑 · 2026-10-08
- [x] [**Calibre**](net-kovidgoyal-calibre.md) · `net.kovidgoyal.calibre` — C + Homebrew（仅 brew 装的拷贝；直装 unknown）· preview 轨（同 id，版本第三段 ≥100，未接）· changelog 结构化 ✓（无分类标题）· 一键（brew）✓ · 2026-10-08
- [x] [**Audacity**](org-audacityteam-audacity.md) · `org.audacityteam.audacity` — C + Homebrew `audacity@3`；Audacity 4 是独立 id `…audacity4`（cask `audacity`）· 直装 3.x / 4.x 走 GitHub rule · changelog 3.x / 4.x 各一条，prerelease id 拿 4.x 说明 · Team 3.7.9 起换 `6EPAF2X3PR` · 一键（brew，3.x 与 4.x）✓ · 2026-10-08
- [x] [**Homebrew (BrewUI)**](sh-brew-app.md) · `sh.brew.app` — C (GitHub releases) + Homebrew cask `homebrew-app` · GUI 版本独立于 brew，`brew update` 不升级它 · 运行中一键升级 + Relaunch 实测 ✓ · 2026-09-13
- [x] [**Blender**](org-blenderfoundation-blender.md) · `org.blenderfoundation.blender` — C (`{majorMinor}` 模板) + Homebrew + VendorProbe：stable / alpha / beta / rc，一键 dmg
- [x] [**JetBrains Air**](com-jetbrains-air.md) · `com.jetbrains.air` — C（releases API `AIR`）+ Sparkle（非 Toolbox，eap feed）/ Toolbox（只检测）· 单公开轨 Public Preview，另有公开 nightly feed 未接 · 真包 262.834.70→262.1037.6 ✓ · 非 Toolbox 一键（dmg）✓ · 独立 app 去留未找到官方说法 · 2026-10-08
- [x] [**欧路词典 (Eudic)**](com-eusoft-eudic.md) · `com.eusoft.eudic` — C + Sparkle **1**.27.3 · recipe 的 `source` 就是 appcast 本身：整部历史（1 个 `<h2>` + 34 个 `<h3>`、0 个 `<li>`）塞在最新一条 item 的 `<description>` 里，原本十六年记录全挂在「26.9.0」标题下；34 个标题里 7 个是标签「更新内容」，故按"含点分数字的标题"切而非按标签 · live feed + fixture 双证 29 条 ✓ · 另记两个已修的坑：`CFBundleDisplayName` 是**空串**（行里没名字）、未登录时的登录 sheet 挡住退出（Relaunch 静默失败）· 2026-09-01
- [x] [**Rockxy**](com-amunx-rockxy-community.md) · `com.amunx.rockxy.community` — 曾通过 Sparkle 检测、通过 GitHub Releases 提供结构化日志。两个来源均返回 404，已撤下日志配方 · 2026-12-10
- [x] [**VMPal**](com-tableplus-VMPal.md) · `com.tableplus.VMPal` — C + Sparkle（bundle 不声明 `SUFeedURL`，地址由 `SparkleFeedCatalog` 补）· 单轨 · 真包 0.36 挂载验证 ✓（Team `3X57WP8E8V`）· 一键 dmg：0.35 → 0.36 真机跑通（未运行、以及 app 与 VM 都在运行两种状态；包内容与厂商 dmg 逐项一致）· ⚠️ VM 进程（包内 helper）升级后继续跑旧引擎，duo 的运行检测只看主 bundle · 2026-10-06
- [x] [**GotEmail**](com-voprex-gotemail.md) · `com.voprex.gotemail` — C (`releases.json`，新 decoder `.gotEmailReleases`) + Sparkle · 单轨 · appcast 只留最新一条、dmg 地址不带版本号 · EdDSA + 公证验证 ✓（Team `RQBC2CSG5T`）· 一键（Sparkle dmg）端到端未跑：拿不到上一版 · 2026-10-09
- [x] [**Lorca**](app-lorca.md) · `app.lorca` — C (`Lorca-{version}.md` 模板) + Sparkle · 单轨 · Sparkle 增量包 ✓ · 一键（Sparkle）真机端到端 ✓（未运行 + 运行中）· changelog 结构化 ✓ · 2026-10-09
- [x] [**magpie**](com-yetone-magpie.md) · `com.yetone.magpie` — C (GitHub releases `yetone/magpie-releases`) · 单轨 · install.sh 与 dmg 落地同一个 bundle（Team `LY7MVTUDZG`）· 一键 zip（按架构）· changelog recipe：正文的中文副本与下载说明已切掉 · 一键 zip 未运行时真机跑通 · 运行中一键：暂存的是最新 → Relaunch，暂存旧于最新 → 先清暂存再装（与 Sparkle 同规则，两种真机跑通）· 2026-10-06
- [x] [**Bartender**](com-surteesstudios-Bartender.md) · `com.surteesstudios.Bartender` — C + Sparkle · 6 与 7 同 id、各自声明 feed；7 是付费升级，6 的 probe 钉 `^6\.` · changelog recipe 6 / 7 按版本窗口分 ✓ · 真包 6.6.2 / 7.0.4 / 7.0.5 验证 ✓ · 一键（Sparkle zip）真机端到端 ✓（未运行 + 运行中）· Test Builds 未接 · 2026-10-10

## Electron-covered (auto-detected via the bundle's `app-update.yml`, no version recipe)

- [x] [**Apifox**](cn-apifox-app.md) · 正式版、Alpha 和分轨日志 · 2026-12-08
- [x] [**Alibaba Cloud Client**](com-alibaba-cloud-client.md) · `com.alibaba-cloud.client` · Electron 运行时按服务器、语言和架构取清单；清单中的十六进制 SHA-512 已与签名 ZIP 核对 · 2026-12-01
- [x] [**为知笔记**](cn-wiznote-desktop.md) · `cn.wiznote.desktop` — Electron stable feed, Apple Silicon ZIP and no release notes · 2026-12-13
- [x] [**我来 wolai**](com-wolai-app.md) · `com.wolai.app` — Electron feeds for stable and historical beta releases, both without release notes · 2026-12-13
- [x] [**智谱清言**](com-zhipu-chatglm.md) · `com.zhipu.chatglm` — Electron stable feed, universal ZIP and no release notes · 2026-12-13
- [x] [**石墨文档**](com-shimo-desktop-main.md) · `com.shimo.desktop.main` — 官网 Apple Silicon 正式版使用 Electron 的 shimo 清单，无版本说明 · 2026-12-12
- [x] [**有道云笔记**](ynote-desktop.md) · `ynote-desktop` — C · 官网 Apple Silicon 正式版使用 Electron 的 latest-arm64 清单，保留当版日志分组 · 2026-12-12
- [x] [**Kimi**](com-moonshot-kimichat.md) · `com.moonshot.kimichat` — C · 检测走 ElectronManifestSource · manifest 要带 `noCache` 查询串才过得了 CDN 边缘副本 · 官网 DMG 是安装器 · 2026-09-11
- [x] [**Kimi Code**](com-kimi-code-desktop.md) · `com.kimi.code.desktop` — C（`versionFromTemplate`：每版一个不带版本号的 `changelog.en.md`）· 检测与 zip 一键走 ElectronManifestSource · canary 在私有 GitHub 仓库，不接 · 2026-09-18
- [x] [**新浪财经**](com-sina-stock-desktop.md) · `com.sina.stock.desktop` — C · Grouped release notes and the embedded Electron feed · 2026-12-14
- [x] [**每日英语听力**](com-eusoft-ting-en.md) · `com.eusoft.ting.en` — C · Electron 清单、分节日志和 ZIP · 2026-12-12
- [x] [**每日法语听力**](com-eusoft-ting-fr.md) · `com.eusoft.ting.fr` — C · Stable ZIP and grouped release notes · 2026-12-14
- [x] [**Qoder CN**](com-qodercn-app.md) · `com.qodercn.app` — C · 检测与 zip 一键走 ElectronManifestSource（`static.qoder.com.cn` 的 `latest-mac.yml`）· 与 `com.qoder.app` 是两个产品：bundle id、Team（`9DFNGU9AK5`）、说明页都分开 · 真包 0.3.4 解包验证 ✓ · 2026-09-22
- [x] [**Capy**](ai-capy-desktop.md) · `ai.capy.desktop` + `ai.capy.desktop.nightly` — C（stable）· 检测与 zip 一键走 ElectronManifestSource，两个渠道各自的 `latest-mac.yml`（`/stable/`、`/nightly/`）· 真包 0.4.3 / nightly .226 挂载 + zip 解包验证 ✓（Team `9YWUN5FK23`）· 2026-10-04
- [x] [**Shift**](app-shift.md) · `app.shift` / `app.shift.nightly` — C（Release Please `CHANGELOG.md`）· 2 channels（独立 bundle id）· 检测与 zip 一键走 ElectronManifestSource · Nightly 端到端 ✓ · 2026-10-04
- [x] [**Douchat**](ai-thinkany-douchat.md) · `ai.thinkany.douchat` — Electron manifest 检测 + zip 一键，支持旧签名已授权的新 Team 迁移 · 0.1.29 zip / dmg 哈希、验签、公证通过 · 无 changelog · 2026-11-15
- [x] [**Ducoro**](ai-ducoro-desktop.md) · `ai.ducoro.desktop` — 检测与 zip 一键走 ElectronManifestSource（`static.ducoro.ai/desktop` 的 `latest-mac.yml`）· 真包 2026.1002.354 挂载 + zip 解包验证 ✓（Team `6YU2PK44KX`）· `release.json` 的 `channel: alpha` 是成熟度标签不是另一条轨 · 无结构化 changelog：What's New 只按日期、无版本号 · 包内常驻 `ducoro-cli` daemon，行为同厂商自更新 · 2026-10-04
- [x] [**DeepSeek Harness（官方）**](com-deepseek-dsh.md) · `com.deepseek.dsh` — 检测与 zip 一键走 ElectronManifestSource（`download.deepseek.com` 的 `nightly-mac.yml`，`channel: nightly`）· feed 的 `url`/`sha512`/`path` 是 YAML folded scalar（`>-`），解析器补了 block scalar 支持 · 真包 0.2.1-rc.5 解包 + sha512 验证 ✓（Team `NAN929V4UM`，notarized）· 与社区 `ai.deepseek.dsh.desktop` / `.next` 是两个产品 · C（上游 `deepseek-ai/deepseek-harness` 的 Releases 正文，只收 `-rc.N` 轨；中英双语各一遍）· alpha 轨（2026-11-03）：装机按 `-alpha.N` 认成 Alpha，probe 读 Releases 的 atom feed 取最高版本、再拼版本化 DMG 一键（`…/bin/mac-arm64/deepseek-harness-<version>-mac-arm64.dmg`），changelog 走第二条 recipe（整条 alpha/rc/纯版本轨）；两轨靠 channel 分流 · 2026-11-03

## MyGo-covered (auto-detected via the feed and key linked into the binary, no version recipe)

- [x] [**AgentLens**](io-github-amlun-agentlens.md) · `io.github.amlun.agentlens` — MyGo C · 发布历史 · 关闭及运行中升级均通过 · 2026-12-30
- [x] [**Cleanzo**](com-cleanzo-app.md) · `com.cleanzo.app` — G → MyGo C · 发布历史 · 关闭及运行中升级均通过 · 2026-12-30
- [x] [**CurlGo**](com-echovic-curlgo.md) · `com.echovic.curlgo` — G → MyGo C · 发布历史 · 关闭及运行中升级均通过 · 2026-12-30
- [x] [**Sweep**](app-amlun-sweep.md) · `app.amlun.sweep` — MyGo C · 发布历史 · 关闭及运行中升级均通过 · 2026-12-30
- [x] [**Evergarden**](app-evergarden-desktop.md) · `app.evergarden.desktop` — MyGo 稳定轨与验签一键更新、GitHub 结构化发布说明 · 2026-12-10
- [x] [**Pulse**](com-egoist-pulse.md) · `com.egoist.pulse` — C（历史走 GitHub release 列表）· 检测与 tar.gz 一键走 MyGoUpdateSource · MyGo delta ✓（0.1.30 的 dmg / tar.gz 副本均仅下载 241,362 字节更新至 0.1.31）· 厂商 Ed25519 签名 + Team ID · 真包 0.1.11/0.1.12 ✓ · 一键端到端 ✓（dmg 布局 / tar.gz 布局 / 运行中）· `install.sh` 只装 Linux，无 macOS CLI · 2026-10-13
- [x] [**Downbit**](dev-egoist-downbit.md) · `dev.egoist.downbit` · arm64 稳定版的 MyGo 清单与公钥已纳入夜扫，0.2.9 → 0.2.10 补丁验签通过 · 2026-12-01
- [x] [**Leafmark**](dev-leafmark-app.md) · `dev.leafmark.app` — 检测与 tar.gz 一键走 MyGoUpdateSource（无 recipe）· ad-hoc 签名，一键要打开「无开发者签名」设置 · MyGo delta ✓（未公证，dmg 副本也能吃）· changelog 结构化 ✓（manifest notes 按版本拆）· 一键端到端 ✓（设置开 / 运行中 / 设置关→拒绝）· 2026-10-13
- [x] [**Mayoi**](dev-mayoi-editor.md) · `dev.mayoi.editor` — C（历史读仓库 `CHANGELOG.md`，19 版全）· 检测与 tar.gz/delta 一键走 MyGoUpdateSource · Developer ID + 公证 · MyGo delta ✓ · 真包 0.1.0/0.10.0/0.11.0 ✓ · 一键端到端 ✓ · 2026-10-18

## Sparkle-covered (auto-detected, no custom recipe)

本节按常用直装版的检测方式归类。个别旧版需要补充或迁移更新地址，详见对应审计。

- [x] [**CresoEdit**](dev-cresoedit-app.md) · `dev.cresoedit.app` — S C · 发布历史 · 关闭及运行中升级均通过 · 2026-12-30
- [x] [**Keyameleon**](dev-fedemas-keyameleon.md) · `dev.fedemas.keyameleon` — S C · 旧地址 404 · 关闭及运行中升级均通过 · 2026-12-30
- [x] [**Perch**](app-perch-mac.md) · `app.perch.mac` — S C · 0.4.0 以前手动迁移 · 关闭及运行中升级均通过 · 2026-12-30
- [x] [**Seven**](com-crissun-seven.md) · `com.crissun.seven` — S C · 旧通用源停止更新 · 关闭及运行中升级均通过 · 2026-12-30
- [x] [**SpotAsk**](com-spotask-app.md) · `com.spotask.app` — S C · 补缺失的地址 · 关闭及运行中升级均通过 · 2026-12-30
- [x] [**VoxCarrel**](app-voxcarrel-VoxCarrel.md) · `app.voxcarrel.VoxCarrel` — S C · 发布历史 · 关闭及运行中升级均通过 · 2026-12-30
- [x] [**Noda**](app-noda-mac.md) · S · 0.2.4 直装版新增签名 appcast，旧版保留 GitHub · 2026-12-28

- [x] [**Itsypad**](com-nickustinov-itsypad.md) · S · 1.20.0 直装版签名 DMG，旧版仍走 GitHub · 2026-12-21
- [x] [**Itsytv**](com-itsytv-app.md) · S · 1.11.2 直装版签名 DMG，旧版仍走 GitHub · 2026-12-21
- [x] [**YesPlayMusic**](com-0xtangerine-yesplaymusic.md) · S C · Sparkle feed, signed updates and structured notes with a manual migration notice for Electron · 2026-12-14
- [x] [**CleanMyMac X 中国版**](com-macpaw-zh-CleanMyMac4.md) · `com.macpaw.zh.CleanMyMac4` — S · 补足中国版更新源、结构化日志与整包夜扫 · 2026-12-12
- [x] [**网易有道翻译**](com-youdao-YoudaoDict.md) · `com.youdao.YoudaoDict` — S · 官方 DMG 夜扫 · 2026-12-12
- [x] [**Rockshot**](ai-qiaomu-rockshot.md) · `ai.qiaomu.rockshot` — S+C · Embedded Sparkle feeds, archive verification and release history · 2026-12-14
- [x] [**StrokeMouse**](com-strokemouse-app.md) · `com.strokemouse.app` — S+C · Runtime arm64 Sparkle feed and release history · 2026-12-14
- [x] [**Claude Duet**](com-anthropic-aibo-macOS.md) · `com.anthropic.aibo.macOS` — S · 夜扫检查正式版 Sparkle feed 及 ZIP 内应用的 Developer ID 签名 · 2026-12-11
- [x] [**AdGuard**](com-adguard-mac-adguard.md) · `com.adguard.mac.adguard` — S+C · 三轨 Sparkle 与签名下载、macOS Installer 交接及历史 feed 监控 · 2026-12-10
- [x] [**Core Tunnel**](io-coressh-tunnel-direct.md) · `io.coressh.tunnel-direct` — S · 官网正式版与夜间安装包监控 · 2026-12-12
- [x] [**Itsycal**](com-mowglii-ItsycalApp.md) · `com.mowglii.ItsycalApp` — S · 官网正式版与夜间安装包监控 · 2026-12-12
- [x] [**Medis**](li-zihua-medis2.md) · `li.zihua.medis2` — S · 官网正式版与夜间安装包监控 · 2026-12-12
- [x] [**RewriteBar**](com-m91michel-rewritebar.md) · `com.m91michel.rewritebar` — S · 官网正式版与夜间安装包监控 · 2026-12-12
- [x] [**OpenClip**](com-openclip-OpenClip.md) · `com.openclip.OpenClip` — S · 官方 appcast 和签名 ZIP · 2026-12-10
- [x] [**Roost**](app-roostmail-mac.md) · `app.roostmail.mac` — S · 官方 appcast 和签名 DMG · 2026-12-10
- [x] [**印象笔记**](com-yinxiang-mac.md) · `com.yinxiang.Mac` — S+C · 官网稳定版 Sparkle 与按版本、分组显示的中文更新日志 · 2026-12-12
- [x] [**LinearMouse**](com-lujjjh-LinearMouse.md) · `com.lujjjh.LinearMouse` — S+B · 正式版与 Beta 原地升级、历史 feed 及旧版检测经 VM 验证 · 2026-12-10
- [x] [**DockDoor**](com-ethanbills-DockDoor.md) · 官网正式版、Beta 与旧版换包及结构化日志经 VM 验证 · 2026-12-10
- [x] [**FineTune**](com-finetuneapp-FineTune.md) · `com.finetuneapp.FineTune` — S+C · 官网正式版与早期副本换包及结构化日志经 VM 验证 · 2026-12-10

- [x] [**Crisp**](com-crisp-app.md) · S · 官网正式版与夜间安装包监控 · 2026-12-10
- [x] [**SubEthaEdit**](de-codingmonkeys-SubEthaEdit-MacFULL.md) · `de.codingmonkeys.SubEthaEdit.MacFULL` — S · 官网正式版与夜间安装包监控 · 2026-12-12
- [x] [**ProcessSpy**](com-itone-ProcessSpy.md) · `com.itone.ProcessSpy` — S · 官网正式版与夜间安装包监控 · 2026-12-12
- [x] [**Tungsten Edge**](com-caye-macosdockcc-v2.md) · `com.caye.macosdockcc.v2` — S · 官网正式版与夜间安装包监控 · 2026-12-12
- [x] [**Sloth**](org-sveinbjorn-Sloth.md) · `org.sveinbjorn.Sloth` — S · 官网正式版与夜间安装包监控 · 2026-12-12
- [x] [**CodeRunner**](com-krill-CodeRunner.md) · `com.krill.CodeRunner` — S · 官网正式版与夜间安装包监控 · 2026-12-12
- [x] [**Mole**](com-tw93-MoleApp.md) · `com.tw93.MoleApp` — S · 官网正式版与夜间安装包监控 · 2026-12-12
- [x] [**Hyperkey**](com-knollsoft-Hyperkey.md) · S · 官网正式版与夜间安装包监控 · 2026-12-10
- [x] [**Reminders MenuBar**](br-com-damascenorafael-reminders-menubar.md) · S · 官网正式版与夜间安装包监控 · 2026-12-10
- [x] [**MiaoYan**](com-tw93-miaoyan.md) · S · 官网正式版与夜间安装包监控 · 2026-12-10
- [x] [**Petrichor**](org-Petrichor.md) · S · 官网正式版与夜间安装包监控 · 2026-12-10
- [x] [**DevKnife**](com-solotuna-devknife.md) · `com.solotuna.devknife` — S · 官网正式版与夜间安装包监控 · 2026-12-12
- [x] [**DisplayBuddy**](com-sids-DisplayBuddy.md) · `com.sids.DisplayBuddy` — S · 官网正式版与夜间安装包监控 · 2026-12-12
- [x] [**Zipic**](studio-5km-zipic.md) · `studio.5km.zipic` — S · 官网正式版与夜间安装包监控 · 2026-12-12
- [x] [**SideNotes**](com-apptorium-SideNotes-paddle.md) · `com.apptorium.SideNotes-paddle` — S · 官网正式版与夜间安装包监控 · 2026-12-12
- [x] [**Dropzone**](com-aptonic-Dropzone4.md) · `com.aptonic.Dropzone4`、`com.aptonic.Dropzone5` — S · 两个大版本的官网正式版与夜间安装包监控 · 2026-12-12
- [x] [**Spokenly**](app-spokenly.md) · S · 官网正式版与夜间安装包监控 · 2026-12-10

- [x] [**HagimiMonitor**](com-acerola-hagimi-monitor-direct.md) · `com.acerola.hagimi-monitor.direct` — S+G+C · Direct feed, signature checks and history. The original ID distinguishes early GitHub and App Store copies. · 2026-12-14
- [x] [**Hammerspoon**](org-hammerspoon-Hammerspoon.md) · S+C · 官网 v1 正式版、结构化日志与夜间安装包监控 · 2026-12-10
- [x] [**KeyCastr**](io-github-keycastr.md) · S+C · 官网正式版与夜间安装包监控 · 2026-12-10
- [x] [**QLMarkdown**](org-sbarex-QLMarkdown.md) · S · 官网正式版与夜间安装包监控 · 2026-12-10
- [x] [**Syntax Highlight**](org-sbarex-SourceCodeSyntaxHighlight.md) · S · 官网正式版与夜间安装包监控 · 2026-12-10
- [x] [**Pika**](com-superhighfives-Pika.md) · `com.superhighfives.Pika` — S+B+C · 官网正式版、Beta、历史副本共四次 VM 原地升级，两条渠道保留结构化日志 · 2026-12-10
- [x] [**Transmission**](org-m0k-transmission.md) · 正式和 Beta 的结构化发布记录 · VM 原地升级 4.1.4、两个公开 Beta 和 2.84 至 4.1.5 · 2026-12-10
- [x] [**Input Source Pro**](com-runjuu-Input-Source-Pro.md) · Sparkle 跟随正式版和 Beta 选择，双轨安装包夜扫 · 2026-12-12
- [x] [**Easydict**](com-izual-Easydict.md) · 通用 Sparkle 正式版与 Beta · 2026-12-08
- [x] [**Bob**](com-ripperhe-Bob.md) · 历史社区版 Sparkle、现行 App Store · 2026-12-08
- [x] [**Scapple**](com-literatureandlatte-scapple.md) · `com.literatureandlatte.scapple` — S+C · 官网正式版与结构化发布记录 · 2026-12-08

- [x] [**迅雷**](com-xunlei-thunder.md) · `com.xunlei.Thunder` — S+C · 补全官网签名 appcast 与分版本 RSS 日志 · 2026-12-07
- [x] [**Transmit 5**](com-panic-Transmit.md) · `com.panic.Transmit` — S+C · 官网正式版按产品参数读取 Sparkle feed，一键适用于 5.6+，逐版日志保留分节 · 2026-12-05

- [x] [**Applite**](dev-aerolite-Applite.md) · `dev.aerolite.Applite` — S+C · 正式版检测、安装包夜扫与结构化日志 · 2026-12-12
- [x] [**Cadran**](ilyomix-Cadran.md) · `ilyomix.Cadran` — S+C · 正式版检测、安装包夜扫与结构化日志 · 2026-12-12
- [x] [**Capso**](com-awesomemacapps-capso.md) · `com.awesomemacapps.capso` — S+C · 正式版检测、安装包夜扫与结构化日志 · 2026-12-12
- [x] [**Clipy**](com-clipy-app-Clipy.md) · `com.clipy-app.Clipy` — S · 正式版检测、整包夜扫与厂商迁移提示 · 2026-12-12
- [x] [**Keyboard Cowboy**](com-zenangst-Keyboard-Cowboy.md) · `com.zenangst.Keyboard-Cowboy` — S+C · 正式版检测、安装包夜扫与结构化日志 · 2026-12-12
- [x] [**OpenDisplay**](com-peetzweg-opensidecar-mac.md) · `com.peetzweg.opensidecar.mac` — S+C · 正式版检测、安装包夜扫与结构化日志 · 2026-12-12
- [x] [**PortKiller**](com-portkiller-app.md) · `com.portkiller.app` — S+C · 正式版检测、安装包夜扫与结构化日志 · 2026-12-12
- [x] [**SiliconScope**](ai-calidalab-SiliconScope.md) · `ai.calidalab.SiliconScope` — S+C · 正式版检测、安装包夜扫与结构化日志 · 2026-12-12
- [x] [**AirStats**](com-airstat-AirStats.md) · `com.airstat.AirStats` — S · 正式版检测与安装包夜扫 · 2026-12-12
- [x] [**KiwiDesk**](com-kiwicanopy-kiwidesk.md) · `com.kiwicanopy.kiwidesk` — S · 正式版检测与安装包夜扫 · 2026-12-12
- [x] [**OhMyShot**](io-github-fzlzjerry-ohmyshot.md) · `io.github.fzlzjerry.ohmyshot` — S · 正式版检测与安装包夜扫 · 2026-12-12
- [x] [**Peel**](com-tuguidragos-Peel.md) · `com.tuguidragos.Peel` — S · 正式版检测与安装包夜扫 · 2026-12-12
- [x] [**Purge**](io-getpurge-app.md) · `io.getpurge.app` — S · 正式版检测与安装包夜扫 · 2026-12-12
- [x] [**Tactile**](com-masonchen-Tactile.md) · `com.masonchen.Tactile` — S · 正式版检测与安装包夜扫 · 2026-12-12
- [x] [**Bartu**](com-bartuerdem-Bartu.md) · `com.bartuerdem.Bartu` — S+C · Stable release, changelog and archive monitoring · 2026-12-13
- [x] [**Clipstack**](com-chiranjeebhub-clipstack.md) · `com.chiranjeebhub.clipstack` — S+C · Stable release, changelog and archive monitoring · 2026-12-13
- [x] [**Compositor**](com-wonderassembly-compositor.md) · `com.wonderassembly.compositor` — S+C · Stable release, changelog and archive monitoring · 2026-12-20
- [x] [**Device Hub Pro**](io-github-gitemre-devicehubpro.md) · `io.github.gitemre.devicehubpro` — S+C · Stable release, changelog and archive monitoring · 2026-12-13
- [x] [**Winc**](com-deeix-winc.md) · `com.deeix.winc` — Stable / Nightly 分别使用包内签名 Sparkle 源，稳定版读取 GitHub 更新日志 · 2026-12-25
- [x] [**Dimmerly**](rs-in-olujic-dimmerly.md) · `rs.in.olujic.dimmerly` — S+C · Stable and early builds, release notes and archive monitoring · 2026-12-13
- [x] [**Fader**](dev-pantafive-fader.md) · `dev.pantafive.fader` — S+G+C · Stable and early builds, release notes and archive monitoring · 2026-12-13
- [x] [**Farol**](dev-farol-Farol.md) · `dev.farol.Farol` — S+C · Stable and early builds, release notes and archive monitoring · 2026-12-13
- [x] [**Meboki**](com-meboki-app.md) · `com.meboki.app` — S · Stable release and archive monitoring · 2026-12-13
- [x] [**PullBull**](io-github-rustycamper-pullbull.md) · `io.github.rustycamper.pullbull` — S · Stable release and archive monitoring · 2026-12-13
- [x] [**Purr**](com-arunbrahma-purr.md) · `com.arunbrahma.purr` — S · Legacy feed, native release notes and archive monitoring · 2026-12-13
- [x] [**Seawall**](com-nikitaverba-Seawall.md) · `com.nikitaverba.Seawall` — S+C · Stable release, changelog and archive monitoring · 2026-12-13
- [x] [**Splat**](local-splat.md) · `local.splat` — S+C · Stable and early builds, release notes and archive monitoring · 2026-12-13
- [x] [**Stenografista**](com-pantafive-stenografista.md) · `com.pantafive.stenografista` — S+C · Stable release, changelog and archive monitoring · 2026-12-13
- [x] [**Termstead**](com-pavelkhorenyan-Termstead.md) · `com.pavelkhorenyan.Termstead` — S · Stable release and archive monitoring · 2026-12-13
- [x] [**Gifox 2**](com-gifox-gifox2.md) · `com.gifox.gifox2` — S+C · 官网正式 feed 与结构化发布记录 · 2026-11-29

- [x] [**One Switch**](studio-fireball-OneSwitch.md) · `studio.fireball.OneSwitch` — S+B（官网正式版与显式开启的 Beta）+ C（所选版本和语言的发布页）· VM 一键升级 429 → 440 及主进程和 XPC 重启通过 · 1.x → 2.x 由厂商更新器处理 · 2026-11-28

- [x] [**Tower**](com-fournova-Tower3.md) · `com.fournova.Tower3` — S+B（通过应用偏好选择正式版或 Beta）+ C（按轨道和 build 的结构化历史）· 校验目标 build 的官网 ZIP 一键更新 · 2026-12-05

- [x] [**ONLYOFFICE**](asc-onlyoffice-ONLYOFFICE.md) · `asc.onlyoffice.ONLYOFFICE` — S（官网包内 ARM、Intel 和旧 Intel appcast）+ C（官方版本历史与迁移提示）· 2026-11-28

- [x] [**Royal TSX**](com-lemonmojo-RoyalTSX-App.md) · `com.lemonmojo.RoyalTSX.App` — S（v6 stable、v26 stable/beta 各用包内 feed）· v6 一键 DMG 实测 · Sparkle HTML 日志保留标题和首条 · 2026-11-28
- [x] [**Ukelele**](org-sil-ukelele.md) · `org.sil.ukelele` — S（补全厂商 feed，隔离 beta 条目）+ C（厂商版本历史）· 2026-11-28
- [x] [**MagicQuit**](com-MagicQuit.md) · `com.MagicQuit` — S（旧 DMG 补全官方 feed）+ C（发布标签内的 Markdown）· 2026-11-28
- [x] [**Acorn 8**](com-flyingmeat-Acorn8.md) · `com.flyingmeat.Acorn8` — S+B（stable/beta 官方 feed）· feed 内联结构化日志 · 2026-11-28
- [x] [**Audio Hijack**](com-rogueamoeba-audiohijack.md) · `com.rogueamoeba.audiohijack` — S（官网 stable feed 补全）· 2026-11-26
- [x] [**Rogue Amoeba**](com-rogueamoeba-airfoil.md) · Airfoil、Airfoil Satellite、Farrago、Fission、Loopback、Piezo、SoundSource — S（官网正式版 feed 补全）· 2026-11-26

- [x] [**RapidAPI for Mac / Paw**](com-luckymarmot-Paw.md) · `com.luckymarmot.Paw` — S（feed 补全）· 4.5.4→4.5.5 一键 ZIP ✓（停用/运行中）· 结构化日志（保留分节）✓ · 2026-11-16

- [x] [**iTerm2**](com-googlecode-iterm2.md) · `com.googlecode.iterm2` — S+B · stable/nightly ✓ · test release ✓（`ITerm2Channel`）· 一键 ✓ · changelog recipe ✓（stable/test release）· 2026-10-08
- [x] [**Arc**](company-thebrowser-Browser.md) · `company.thebrowser.Browser` — S · 一键（delta）✓ · Early Birds 需申请，RC 包自带 feed，不做 binding · changelog 原文 · 2026-10-08
- [x] [**Dia Browser**](company-thebrowser-dia.md) · `company.thebrowser.dia` — S · 真包 1.51.0/1.51.1/RC 1.52.0 验证 ✓ · 一键（delta）✓ · Early Birds（RC）需申请，RC 包自带 feed，不做 binding · changelog 结构化（无分节）· 2026-10-08
- [x] [**Rectangle**](com-knollsoft-Rectangle.md) · `com.knollsoft.Rectangle` — S · 一键（delta）✓ · changelog 结构化 · 2026-10-08
- [x] [**IINA**](com-colliderli-iina.md) · `com.colliderli.iina` — S+B · stable/beta（`IINAChannel`）· 一键（delta）✓ · changelog recipe ✓ · 2026-10-08
- [x] [**Proxyman**](com-proxyman-NSProxy.md) · `com.proxyman.NSProxy` — S · 一键 ✓ · changelog recipe（GitHub）✓ · 2026-10-08
- [x] [**MonitorControl**](app-monitorcontrol-MonitorControl.md) · `app.monitorcontrol.MonitorControl` — S+B · 一键 ✓ · beta 开关（`MonitorControlChannel`，feed 尚无 beta）· changelog recipe ✓ · 2026-10-08
- [x] [**RuntimeViewer**](com-JH-RuntimeViewer.md) · `com.JH.RuntimeViewer` — S+B · stable/beta（`RuntimeViewerChannel`）· 一键 ✓（含 beta、无 Sparkle 的 1.x）· changelog recipe ✓（stable/beta）· 2026-10-18
- [x] [**AirBuild**](plus-yellow-AirBuild.md) · `plus.yellow.AirBuild` — S+B · stable/beta（`AirBuildChannel`）· 一键 ✓（不运行 / 运行中）· changelog ✗（厂商不发）· 2026-10-19
- [x] [**Maccy**](org-p0deje-Maccy.md) · `org.p0deje.Maccy` — S · 检测 + changelog 结构化 ✓ · 一键未跑 · 2026-10-08
- [x] [**TrellisWM**](app-trellisui-trelliswm.md) · `app.trellisui.trelliswm` — S · 一键（delta）✓ 0.9.4→0.9.5 · changelog recipe ✓（版本说明页按 `<h1>` 拆、分节保留）· 运行中一轮 ✓（未授辅助功能权限，系统设置前后一致）· 2026-10-19
- [x] [**Keka**](com-aone-keka.md) · `com.aone.keka` — S · 检测 ✓ · changelog recipe（GitHub）✓ · 一键未跑 · 2026-10-08
- [x] [**Vivaldi**](com-vivaldi-Vivaldi.md) · `com.vivaldi.Vivaldi` — S · 真包 8.2.4133.83/.84 验证 ✓ · 一键（delta）✓ · Snapshot 为独立 bundle id · changelog recipe（stable + Snapshot）· 2026-10-08
- [x] [**OBS**](com-obsproject-obs-studio.md) · `com.obsproject.obs-studio` — S · 真包 32.2.1/32.2.2/33.0.0-beta5/beta6 验证 ✓ · stable 一键（delta）端到端 ✓ · beta `UpdateBranch` 绑定 ✓ · changelog recipe（feedPagePattern）✓ · 2026-10-08
- [x] [**滴答清单 / TickTick**](com-TickTick-task-mac.md) · `com.TickTick.task.mac` — S · 正式版更新清单和签名 DMG · 2026-12-12
- [x] [**MWeb Pro**](com-coderforart-MWeb3.md) · `com.coderforart.MWeb3` — S · Signed Pro 4 ZIP, patches and multilingual notes · 2026-12-14
- [x] [**HandBrake**](fr-handbrake-HandBrake.md) · `fr.handbrake.HandBrake` — S · 一键 ✓ · changelog recipe（GitHub）✓ · 2026-10-08
- [x] [**Typeless**](now-typeless-desktop.md) · `now.typeless.desktop` — P+C · electron-builder feed (VendorProbe) · 一键 dmg + sha512 · 结构化 changelog（gzip __NEXT_DATA__，含图）· channel-verify ✓ · 2026-06-19
- [x] [**OpenClaw**](ai-openclaw-mac.md) · `ai.openclaw.mac` — S · 真包 2026.9.7/2026.9.8（universal + arm64）验证 ✓ · 一键 ✓ · beta/extended-stable Sparkle 轨（客户端有，feed 暂无带标签条目，未 binding）· changelog 结构化（分节标题 ✓）· 2026-10-08
- [x] [**Superwhisper**](com-superduper-superwhisper.md) · `com.superduper.superwhisper` — S · 真包 2.19.1/2.19.2 验证 ✓ · 一键 ✓ · `includeBetaUpdates` 键（机制未证实）· changelog 结构化（粗体分节标题 ✓）· 2026-10-08
- [x] [**CodexBar**](com-steipete-codexbar.md) · `com.steipete.codexbar` — S · 真包 v0.56.1 验证 ✓（SUFeedURL 指向 repo 内 appcast.xml；ChangelogCatalog 已有 GitHub 兜底条目）· 2026-08-30
- [x] [**ClaudeBar**](com-tddworks-claudebar.md) · `com.tddworks.claudebar` — S · 真包 v0.4.85 解包验证 ✓ · 2026-08-30
- [x] [**VoiceInk**](com-prakashjoshipax-VoiceInk.md) · `com.prakashjoshipax.VoiceInk` — S · 真包 v2.13 挂载验证 ✓ · 2026-08-30
- [x] [**Mac Performance Monitor**](uk-co-bzwrd-macperfmonitor.md) · `uk.co.bzwrd.macperfmonitor` — S(stable) C · 检测本来就通（bundle 自带 `SUFeedURL`，指向 release 资产）· 1.7.1 及以前 **appcast 一条说明都没有**（无 `releaseNotesLink`/`fullReleaseNotesLink`/`description`）、release 正文只有一句"See CHANGELOG.md"（2.0.0 起 appcast 唯一的那条带 HTML `description`，正文也带完整说明，都只覆盖最新一版；2026-09-14 复测），已加 recipe 解仓库的 Keep-a-Changelog 文件（2026-09-06 为 17 条，2026-09-14 复测 19 条，`[Unreleased]` 排除）· 用户报 #374 · 未验真包 · 2026-09-06
- [x] [**GitHub Copilot for Xcode**](com-github-CopilotForXcode.md) · `com.github.CopilotForXcode` — S(stable+prerelease) C · 两轨 tag 过、共享 bundle id · **两轨真包验证 ✓**（stable 0.51.0 未被推 prerelease；prerelease 0.51.182 留在本轨）· feed 与 release 正文都无实质说明，已加 recipe 解 repo 的 `CHANGELOG.md`（21 条）· 2026-08-31
- [x] [**MacWhisper**](com-goodsnooze-MacWhisper.md) · `com.goodsnooze.MacWhisper` — S C · 真包 14.8 解包验证 ✓ · feed 全无 inline，只有 `releaseNotesLink`，当前条目共用同一张**不分版本**的总页（2026-09-14：211 条里 179 条，含最新）；已加 recipe 解那张页（121 条）· ⚠️ `api.whispertranscribe.com` 是另一个 app · 2026-08-31
- [x] [**ChatGPT Atlas**](com-openai-atlas.md) · `com.openai.atlas` — S · ⚠️ **已停产**（OpenAI 2026-08-09 停止运行，feed 停在 1.2026.189.1）· 真包挂载验证 ✓ · 原审计误称「无 delta」，实测 head 条目 5 个 `<sparkle:deltas>`；无 changelog · 2026-08-31
- [x] [**Perplexity**](ai-perplexity-macv3.md) · `ai.perplexity.macv3` — S · 真包 26.34.0 挂载验证 ✓（公证已恢复，一键可用）· ⚠️ **无 changelog**（feed 无 inline；docs.perplexity.ai 那份是 API 的，不是桌面端）· 2026-08-31
- [x] [**TypeWhisper**](com-typewhisper-mac.md) · `com.typewhisper.mac` — S(stable+rc+daily) C · 三轨 tag 过、共享 bundle id · 真包 1.6.0/rc2/daily 三轨验证 ✓ · **rc 轨当时被判成 stable**（rc 包 short 也是 `1.6.0`），引擎已修 + 装 rc2 上机复验 · changelog 走官网 recipe（feed 无 inline；页面 mac/Windows 混排，须锚平台徽章）· 2026-08-31
- [x] [**OpenUsage**](com-robinebers-openusage.md) · `com.robinebers.openusage` — S(stable+beta) C · 真包 v0.7.10 挂载验证 ✓（beta 显式 channel tag，beta 包实测正确升 stable）· **feed 51 条全无 `<description>`**，changelog 读 GitHub releases（stable+beta 两条 recipe，2026-10-10；之前是 `ChangelogCatalog` 兜底页，2026-08-31 补，仍留作兜底）· 2026-08-31
- [x] [**Supacode**](app-supabit-supacode.md) · `app.supabit.supacode` — S · default+tip 两轨真包验证 ✓（tip 经 build 反查推断，零 recipe）· **2026-08-31 复验发现 tip 轨当时被判成 default**（tip 包 short 与 default 条目同为 `0.10.8`，渠道推断按文档序先撞上 short），引擎已修为两趟匹配；tip 条目本身无 changelog · 2026-08-31
- [x] [**PDF Expert**](com-readdle-PDFExpert-Mac.md) · `com.readdle.PDFExpert-Mac` — S C · ⚠️ bundle 的 `SUFeedURL` 指着一份 **2022 年冻结**的 feed（build 764），其中一条没有 `maximumSystemVersion`，于是通用 Sparkle 源在现代 Mac 上读到 2.5.22 并判「已是最新」——零报错、cask 又是 `auto_updates` 无人兜底，这个 app 一直是隐形的。新增 `SparkleFeedCatalog.supersededFeeds` 按**死地址**（不是 bundle id）换到 pem3 feed；判据是 pem3 的 `edSignature` 用装机 bundle 自己的 `SUPublicEDKey` 验签通过 ✓。changelog 走 recipe 解 `fullReleaseNotesLink` 那张页（88 条，appcast 那份只有最新一版）· **一键真机端到端 ✓**（降到官方 3.13.1 再让引擎装回 3.13.2，走的是 781 KB 增量包而非 128 MB 全量，签名/公证/回滚点全绿）· 2026-09-04
- [x] [**CodeEdit**](app-codeedit-CodeEdit.md) · `app.codeedit.CodeEdit` — S · 每个 release 的 appcast 只有一条、且都打 `dev` tag（没有默认 channel），落后一版的副本会读成 unknown；加常量 `ChannelBinding` 放行 `dev` · 真包 v0.3.6 挂载验证 ✓ · 2026-09-12
- [x] [**Osaurus**](com-dinoki-osaurus.md) · `com.dinoki.osaurus` — S · feed 每条 item 都打 `release` tag（没有默认 channel），不在 feed 里的旧副本会读成 unknown；加常量 `ChannelBinding` 放行 `release` · beta 厂商未发过，未接 · 真包 0.25.14 / 0.25.13 挂载验证 ✓ · 2026-09-29
- [x] [**coconutBattery**](com-coconut-flavour-coconutBattery.md) · `com.coconut-flavour.coconutBattery` — S · cask 是 `auto_updates`（Homebrew 让位），Sparkle 排在前面先应答 · 签名 feed，通用一键 ✓ · 真包 4.4.0 验证 ✓ · 2026-09-14 feed 无 beta 条目（08-29 有），beta needs-verify · 2026-09-14 复核
- [x] [**DaisyDisk**](com-daisydiskapp-DaisyDiskStandAlone.md) · `com.daisydiskapp.DaisyDiskStandAlone` — S · MAS 副本 `com.daisydiskapp.DaisyDisk` 由 App Store 通用覆盖 · cask `auto_updates` 不影响，Sparkle 先应答 · 无 EdDSA（只有 DSA），通用一键 ✓（code signature + Team 闸）· 真包 4.34.2 验证 ✓ · 2026-09-14 复核
- [x] [**SuperCmd**](com-supercmd-SuperCmd.md) · `com.supercmd.SuperCmd` — S(v2 stable) S(v2 beta，独立 id `com.supercmd.SuperCmd.beta`、独立 feed) G(v1 `com.supercmd.app`，**detection-only**) · 同名两个 app：v2 闭源原生 Sparkle、v1 开源 Electron 已停更，版本号 1.0.0–1.0.7 两边重叠 · 三个真包验证 ✓ · 2026-09-17
- [x] [**ShiftBar**](com-superoutman-ShiftBar-prototype.md) · `com.superoutman.ShiftBar.prototype` — S · 单轨道（发布 workflow 断言 build 单调递增，无 prerelease 分支）· feed 内联 `sparkle:format="markdown"` notes —— **借此修了通用缺口：该属性此前从未被解析**，Markdown notes 一律落到原始文本回落 · feed 只留 1 个 item，releaseHistory 恒为 1 · arm64 + macOS 27 下限由 feed 现读 · 真包 0.1.13 验证 ✓ · 2026-09-20
- [x] [**SwiftVM**](com-swiftvm-app.md) · `com.swiftvm.app` — S+B · Stable/Beta 各自的 feed，Beta 由构建定死（`SwiftVMChannel`）· 2026-10-12 验证 1.0.0 / beta.12 / beta.16，Beta 一键升级 ✓ · GitHub Releases changelog 按轨解析 · 2026-11-23
- [x] [**Sensei**](org-cindori-Sensei.md) · `org.cindori.Sensei` — S · 一键 ✓ · changelog 结构化（Fixed/Improved 分节）· 2026-10-12
- [x] [**Backdrop**](com-cindori-Backdrop.md) · `com.cindori.Backdrop` — S · 一键（delta，壁纸 agent 在跑也可） · changelog 结构化（无分节）· 2026-10-12
- [x] [**Kuvo Box**](run-kuvo-app.md) · `run.kuvo.app` — S + 精确旧 feed 修正 · 版本/下载归属独立 Box 仓库 · 一键 ✓ VM 0.1.2→0.1.3（静止/运行/重启） · 原生日志 ✓ What's new / Fixes · 2026-11-15
- [x] [**Kuvo Code**](run-kuvo-code.md) · `run.kuvo.code` — S + binding · stable/beta · 检测/一键/原生日志 ✓ VM 0.7.1→0.7.2、0.8.0-beta.1；实切 beta 开关与暂存交接 · 2026-11-15
- [x] [**Seedmux**](com-xx-seedmux.md) · `com.xx.seedmux` — S · arm64/x86_64 各自 feed · 一键（delta）不运行 ✓、运行中（守护进程换新）✓ · changelog 结构化（双语、无分节）· 2026-10-15
- [x] [**Tamio**](sb-moe-tamio.md) · `sb.moe.tamio` — S · 单轨 · changelog recipe ✓（仓库 CHANGELOG.md，分节保留）· 一键真机端到端 ✓（不运行 + 运行中）· 首启许可窗挡退出，restart 未验 · 2026-10-19
- [x] [**Loon**](com-loon-Loon.md) · `com.loon.Loon` — S · 单轨 · 一键真机不运行 ✓、运行中（未激活）✓，扩展/helper 升级仅静态分析· changelog 结构化（inline 列表，无分节）· 2026-10-21
- [x] [**Rex**](com-superlogical-rex.md) · `com.superlogical.rex` — S + binding · Stable / Preview / Snapshot · Universal 与 arm64 六条签名 feed · 2026-12-04

## App Store distribution

- [x] [**酷狗音乐**](com-kugou-mac-Music.md) · 官网 Mac 下载由 App Store 分发 · 2026-12-08
- [x] [**连连控 AskLink**](com-asklink-AskLink.md) · 官网个人版 Mac 下载由 App Store 分发 · 2026-12-08
- [x] [**iShot**](cn-better365-ishot.md) · iShot 与 Pro 由 App Store 分发 · 2026-12-08
- [x] [**iBar**](cn-better365-iBar.md) · iBar 与 Pro 各走商店渠道 · 2026-12-08

## Investigated — blocked safely

- [x] [**CotEditor**](com-coteditor-CotEditor.md) · `com.coteditor.CotEditor` — P(stable/beta) B · **两轨全接（GitHub 两条规则 + ChannelBinding，一键 ✓，Team HT3Z3A72WZ 两轨真包核对）**；appcast **故意不读**——它只留一个预发布名额，旧 beta 副本找不到自己会被推 `7.0.9` 这个 marketing 降级包（守卫见 #368），换 GitHub 后渠道由 tag 和 `checksUpdatesForBeta` 决定，盲区消失 · 2026-09-06
- [x] [**TRAE**](com-trae-app.md) · `com.trae.app` — P（官网下载 API，arm64 / x64 各一条，一键 dmg ✓ 端到端）· 跟随官网，领先应用内分配 · 3.5.87 → 3.5.104 检测 ✓ · changelog 结构化 ✓（docs 页，2026-10-10）· 2026-10-08
- [x] [**macFUSE**](io-macfuse-preferencepanes-macfuse.md) · `io.macfuse.preferencepanes.macfuse` — 装的是 `.prefPane` + `/Library/Filesystems/macfuse.fs`（嵌套的 `macfuse.app` 自报 `1.0`），都不在 `AppScanner` 的扫描目录里；GitHub 侧可行但接不到检查，是扫描模型的缺口不是 recipe 缺口 · 2026-09-14 复核

## 未编入分类（补录 2026-08-30）

这些审计文档早已存在但没有出现在本索引里，`scripts/check_app_audits.py` 上线时发现。

- [x] [**Amp**](com-ampcode-amp-macos.md) · `com.ampcode.amp.macos` — marketing 长期恒 `1.0`，只有 build 走动
- [x] [**百度网盘**](com-baidu-BaiduNetdisk-mac.md) · `com.baidu.BaiduNetdisk-mac`
- [x] [**Raycast**](com-raycast-macos.md) · `com.raycast.macos` — `CFBundleVersion = 0`，不可用作比较
- [x] [**QQ音乐**](com-tencent-QQMusicMac.md) · `com.tencent.QQMusicMac`
- [x] [**VSCodium Insiders**](com-vscodium-VSCodiumInsiders.md) · `com.vscodium.VSCodiumInsiders`

## 仅迁出历史（未审计）

- [ ] [**Adobe Lightroom**](com-adobe-lightroomCC.md) · Creative Cloud 桌面版修复记录
- [ ] [**AmneziaVPN**](com-yourcompany-AmneziaVPN.md) · macOS 发布标签与历史版本标识
- [ ] [**Adobe Photoshop**](com-adobe-Photoshop.md) · 桌面版分版本发布说明

- [ ] [**Antinote**](com-chabomakers-Antinote.md) · `com.chabomakers.Antinote` — 官网两条更新日志及 Setapp 版本
- [ ] [**iCollections**](com-naarak-Collections.md) · `com.naarak.Collections` — 官网 RTF、直装版与商店版身份

- [ ] [**Lens**](com-electron-kontena-lens.md) · `com.electron.kontena-lens` — 仅记录本次 DMG→ZIP 包身份、生产安装与启动验证；未完成全量应用审计
- [ ] [**draw.io**](com-jgraph-drawio-desktop.md) · `com.jgraph.drawio.desktop` — 仅记录本次 DMG→ZIP 包身份、生产安装与启动验证；未完成全量应用审计
- [ ] [**Cherry Studio**](com-kangfenmao-CherryStudio.md) · `com.kangfenmao.CherryStudio` — 仅记录本次 DMG→ZIP 包身份、生产安装与启动验证；未完成全量应用审计
- [ ] [**Bruno**](com-usebruno-app.md) · `com.usebruno.app` — 仅记录本次 DMG→ZIP 包身份、生产安装与启动验证；未完成全量应用审计
- [ ] [**Upscayl**](org-upscayl-Upscayl.md) · `org.upscayl.Upscayl` — 仅记录本次 DMG→ZIP 包身份、生产安装与启动验证；未完成全量应用审计

从 recipe 注释迁出历史、但覆盖情况没审过的 family（格式见上面「从 recipe 注释迁出的历史」），
也收没有审计的新 family 的历史。
这一节的条目**永远是 `- [ ]`**；真审计之后挪到对应分类再打勾。

- [ ] [**LM Studio**](ai-elementlabs-lmstudio.md) · `ai.elementlabs.lmstudio` — 仅迁出历史：`/changelog` 根路径改给 Bionic 的记录
- [ ] [**MarkEdit**](app-cyan-markedit.md) · `app.cyan.markedit` — 仅迁出历史：universal 与 `-apple-silicon` 两个 dmg 的核对
- [ ] [**ChatWise**](app-chatwise.md) · `app.chatwise` — 仅迁出历史：changelog 页 SvelteKit 壳的大小
- [ ] [**Zen Browser**](app-zen-browser-zen.md) · `app.zen-browser.zen` — 仅迁出历史：一键 dmg 的签名核对
- [ ] [**Shottr**](cc-ffitch-shottr.md) · `cc.ffitch.shottr` — 仅迁出历史：`latestVersion` 当时的值、changelog 页结构实测
- [ ] [**1Password**](com-1password-1password.md) · `com.1password.1password` — 仅迁出历史：一键 zip 的下载核对
- [ ] [**Pearcleaner**](com-alienator88-Pearcleaner.md) · `com.alienator88.Pearcleaner` — 仅迁出历史：一键 dmg 的签名核对
- [ ] [**Icon Composer**](com-apple-IconComposer.md) · `com.apple.IconComposer` — 仅迁出历史：独立版与 Xcode 内置版本、官方发布说明的编号
- [ ] [**Xcode**](com-apple-dt-Xcode.md) · `com.apple.dt.Xcode` — 仅迁出历史：release notes SPA 壳 · 另记 `requires`（索引里每个版本的 macOS 下限，同一版本内不等：27.0 RC 要 26.6、27.0 beta 要 26.4）2026-09-15 实测
- [ ] [**Bitwarden**](com-bitwarden-desktop.md) · `com.bitwarden.desktop` — GitHub stable OSS 安装包改名及版别防护实测 · 2026-11-20
- [ ] [**iStat Menus**](com-bjango-istatmenus.md) · `com.bjango.istatmenus` — 仅迁出历史：重发的 zip 里 marketing 不动、只涨 build；改为按 Range 读包内 Info.plist 的版本与 build
- [ ] [**BlueBubbles Server**](com-BlueBubbles-BlueBubbles-Server.md) · `com.BlueBubbles.BlueBubbles-Server` — 仅迁出历史：一键 dmg 的签名核对（Developer ID、未公证）与换装后 Gatekeeper 的未验证项
- [ ] [**Brave Browser Beta / Nightly**](com-brave-Browser.md) · `com.brave.Browser.beta` / `com.brave.Browser.nightly` — 仅迁出历史：arm64 appcast 的签名核对
- [ ] [**MacUpdater**](com-corecode-MacUpdater.md) · `com.corecode.MacUpdater` — 仅迁出历史：一键 dmg 的签名核对
- [ ] [**Macs Fan Control**](com-crystalidea-macsfancontrol.md) · `com.crystalidea.macsfancontrol` — 仅迁出历史：一键 zip 的签名核对
- [ ] [**Things 3**](com-culturedcode-ThingsMac.md) · `com.culturedcode.ThingsMac` — 仅迁出历史：App Store 探测用例的上线核对
- [ ] [**Hidden Bar**](com-dwarvesv-minimalbar.md) · `com.dwarvesv.minimalbar` — 仅迁出历史：空 Sparkle feed 的抓取与一键 zip 核对
- [ ] [**Goose**](com-electron-goose.md) · `com.electron.goose` — 仅迁出历史：repo 改名导致匿名限流的测量
- [ ] [**GitHub Desktop**](com-github-GitHubClient.md) · `com.github.GitHubClient` — 仅迁出历史：两轨 zip 的签名核对、beta `listPageSize` 的测量
- [ ] [**Android Studio**](com-google-android-studio.md) · `com.google.android.studio` — 仅迁出历史：预览渠道旧实现的错误、按发布日期排序的实例
- [ ] [**Antigravity / Antigravity IDE**](com-google-antigravity.md) · `com.google.antigravity` / `com.google.antigravity-ide` — 仅迁出历史：端点的发现、IDE 端点的哨兵测量、changelog 页的 gzip 误读
- [ ] [**Gemini**](com-google-GeminiMacOS.md) · `com.google.GeminiMacOS` — 仅迁出历史：Omaha 版本方案核对、release-notes 页不对应、`NestedAppGuard` 放行 `GeminiAppLauncher`（#1764）
- [ ] [**Alcove**](com-henrikruscon-Alcove.md) · `com.henrikruscon.Alcove` — 仅迁出历史：旧端点 NXDOMAIN、公开 trial 包滞后、changelog 网页的旧形态 · 另记 `minimum_system_version`（公开端点 2026-09-15 实测为 `15 Sequoia`）
- [ ] [**IntelliJ IDEA**](com-jetbrains-intellij.md) · `com.jetbrains.intellij` — 仅迁出历史：版本段数被钉死时的故障
- [ ] [**Orion**](com-kagi-kagimacOS.md) · `com.kagi.kagimacOS` — 仅迁出历史：release notes 页从冻结的 cdn 副本改到 orionbrowser.com、changelog recipe 的实测
- [ ] [**The Unarchiver**](com-macpaw-site-theunarchiver.md) · `com.macpaw.site.theunarchiver` — 仅迁出历史：一键 zip 的签名核对
- [ ] [**Headlamp**](com-microsoft-Headlamp.md) · `com.microsoft.Headlamp` — 仅迁出历史：changelog 条目符号与计数的测量、repo 改名
- [ ] [**Microsoft OneDrive**](com-microsoft-OneDrive.md) · `com.microsoft.OneDrive` — 仅迁出历史：探针换到 updater manifest 的经过（fwlink 停在 26.153）、真包签名核对、changelog recipe 接入实测
- [ ] [**Microsoft OneNote**](com-microsoft-onenote-mac.md) · `com.microsoft.onenote.mac` — 仅迁出历史：套件 pkg 与独立 pkg 的解析核对、changelog recipe 接入实测
- [ ] [**Microsoft Outlook**](com-microsoft-Outlook.md) · `com.microsoft.Outlook` — 仅迁出历史：一键修复经过与 MAU 各 payload 的测量、changelog recipe 接入实测
- [ ] [**VS Code**](com-microsoft-VSCode.md) · `com.microsoft.VSCode` — 仅迁出历史：release 页加 blockquote 导致的回退
- [ ] [**MongoDB Compass**](com-mongodb-compass.md) · `com.mongodb.compass` — 仅迁出历史：download-center JSON 与挂载 dmg 的核对；changelog 选 docs 页的取证
- [ ] [**UURemote（网易UU远程）**](com-netease-uuremote.md) · `com.netease.uuremote` — 官网灰度回退记录、本机同版本缓存及 PKG 安装验证
- [ ] [**ChatGPT（原 Codex 桌面端）**](com-openai-codex.md) · `com.openai.codex` — 仅迁出历史：静态 feed 与灰度端点不一致、`plan_type` 两条轨的测量
- [ ] [**Opera**](com-operasoftware-Opera.md) · `com.operasoftware.Opera` — 仅迁出历史：挂载 dmg 的版本方案核对、group D「只检测」说法的更正
- [ ] [**AweSun**](com-oray-sunlogin-macclient.md) · `com.oray.sunlogin.macclient` — 仅迁出历史：changelog 接口「50 bytes」的复查
- [ ] [**AnyDesk**](com-philandro-anydesk.md) · `com.philandro.anydesk` — 仅迁出历史：一键 dmg 的签名核对、各平台版本号
- [ ] [**Postman**](com-postmanlabs-mac.md) · `com.postmanlabs.mac` — 仅迁出历史：旧正则截断条目的计数
- [ ] [**PureMac**](com-puremac-app.md) · `com.puremac.app` — 仅迁出历史：`cli-v1.0.0` tag 被读成版本号
- [ ] [**Alfred**](com-runningwithcrayons-Alfred.md) · `com.runningwithcrayons.Alfred` — 仅迁出历史：一键 tarball 的核对、changelog 页结构实测
- [ ] [**Shotbase**](com-shotbase-app.md) · `com.shotbase.app` — 仅迁出历史：appcast 条目数
- [ ] [**Spotify**](com-spotify-client.md) · `com.spotify.client` — 仅迁出历史：stub 安装器版本与 cask 的比较、changelog 的排查
- [ ] [**Sublime Merge**](com-sublimemerge.md) · `com.sublimemerge` — 仅迁出历史：一键 zip 的签名核对、「只检测」与 cask livecheck 说法的更正、changelog 段结构实测
- [ ] [**Sublime Text**](com-sublimetext-4.md) · `com.sublimetext.4` — 仅迁出历史：一键 zip 的签名核对、「只检测」与 cask livecheck 说法的更正、changelog 版本改成 "Build NNNN" 的实测
- [ ] [**Telegram Desktop**](com-tdesktop-Telegram.md) · `com.tdesktop.Telegram` — 仅迁出历史：两次挂载 dmg 的核对、文件名改名的时间线
- [ ] [**TigerVNC**](com-tigervnc-tigervnc.md) · `com.tigervnc.tigervnc` — 仅迁出历史：一键 dmg 的核对；changelog 为何用 JSON 正则；2026-10-10 改读 stable RSS（`best_release.json` 的 mac 默认停在 1.16.0）
- [ ] [**Cursor**](com-todesktop-230313mzl4w4u92.md) · `com.todesktop.230313mzl4w4u92` — 仅迁出历史：changelog 页尾吞进页面框架的大小
- [ ] [**Unity Hub**](com-unity3d-unityhub.md) · `com.unity3d.unityhub` — 仅迁出历史：一键 zip 对 `latest-mac.yml` 里 sha512 的字节核对
- [ ] [**VSCodium**](com-vscodium.md) · `com.vscodium` — 仅迁出历史：Insiders 一键 zip 的核对、channel proof 的 tag 计数、`detect` 那段指向的更正；stable 未审计，同 family 的 Insiders 已审计（见上「未编入分类」）
- [ ] [**ToDesk**](com-youqu-todesk-mac.md) · `com.youqu.todesk.mac` — 仅迁出历史：下载页锚点的变化经过、灰度链接排到 GA 前面的复测、改读配置 API 只取 GA 的经过、macOS 更新日志页停更的版本
- [ ] [**Wave Terminal**](dev-commandline-waveterm.md) · `dev.commandline.waveterm` — 仅迁出历史：一键 zip 对 `latest-mac.yml` 里 sha512 的字节核对；changelog 实测
- [ ] [**Kiro**](dev-kiro-desktop.md) · `dev.kiro.desktop` — 仅迁出历史：从下载页换到更新元数据的经过、一键 zip 的核对、RSS 里不带版本号的条目数
- [ ] [**Beekeeper Studio**](io-beekeeperstudio-desktop.md) · `io.beekeeperstudio.desktop` — 仅迁出历史：一键 arm64 dmg 的核对
- [ ] [**Podman Desktop**](io-podmandesktop-PodmanDesktop.md) · `io.podmandesktop.PodmanDesktop` — 仅迁出历史：airgap 包的大小、repo 改名导致匿名限流的测量
- [ ] [**Anki**](net-ankiweb-anki.md) · `net.ankiweb.anki` — 仅迁出历史：已关闭的 folded-build 缺口那段的原文
- [ ] [**kitty**](net-kovidgoyal-kitty.md) · `net.kovidgoyal.kitty` — 官网详细更新日志接入实测
- [ ] [**ImageOptim**](net-pornel-ImageOptim.md) · `net.pornel.ImageOptim` — 仅迁出历史：bundle 的 `SUFeedURL`、一键 `.tar.xz` 的核对
- [ ] [**Bear**](net-shinyfrog-bear.md) · `net.shinyfrog.bear` — 仅迁出历史：App Store 探测用例的上线核对
- [ ] [**GrandPerspective**](net-sourceforge-grandperspectiv.md) · `net.sourceforge.grandperspectiv` — 仅迁出历史：一键 dmg 的核对
- [ ] [**WhatsApp**](net-whatsapp-WhatsApp.md) · `net.whatsapp.WhatsApp` — 仅迁出历史：一键 dmg 的核对、两次 App Store lookup 的版本差、catalog key 大小写那次事故
- [ ] [**Alacritty**](org-alacritty.md) · `org.alacritty` — 仅迁出历史：七个无 Team ID 的 rule 共享说明里的签名核对（2026-10-02 更正：BlueBubbles Server 有 Team ID，移出）
- [ ] [**GIMP**](org-gimp-gimp.md) · `org.gimp.gimp` — 仅迁出历史：`gimp_versions.json` 的实测、`STABLE` 结构说法的更正、包身份核对
- [ ] [**Meld**](org-gnome-Meld.md) · `org.gnome.Meld` — 仅迁出历史：上游与重打包的版本、releases 接口的实测、包身份核对
- [ ] [**Emacs for Mac OS X**](org-gnu-Emacs.md) · `org.gnu.Emacs` — 仅迁出历史：一键 dmg 的挂载核对
- [ ] [**EasyFind**](org-grunenberg-EasyFind.md) · `org.grunenberg.EasyFind` — 仅迁出历史：一键 zip 的核对
- [ ] [**Inkscape**](org-inkscape-Inkscape.md) · `org.inkscape.Inkscape` — 仅迁出历史：媒体主机上 dmg 路径的发现、Intel 说法的更正、wiki TOC 的计数
- [ ] [**DBeaver Community**](org-jkiss-dbeaver-core-product.md) · `org.jkiss.dbeaver.core.product` — 仅迁出历史：一键 dmg 的核对
- [ ] [**LibreOffice**](org-libreoffice-script.md) · `org.libreoffice.script` — 仅迁出历史：镜像重定向的核对、Intel 与架构选择说法的更正、版本段数陷阱的包核对
- [ ] [**LocalSend**](org-localsend-localsendApp.md) · `org.localsend.localsendApp` — 仅迁出历史：「v1.18.0 是最新 macOS 版本」的更正
- [ ] [**pgAdmin 4**](org-pgadmin-pgadmin4.md) · `org.pgadmin.pgadmin4` — 仅迁出历史：两段挂载核对、Intel 说法的更正
- [ ] [**Karabiner-Elements**](org-pqrs-Karabiner-Elements-Settings.md) · `org.pqrs.Karabiner-Elements.Settings` — 仅迁出历史：主 App 的 bundle ID 与 GitHub 发布历史
- [ ] [**qBittorrent**](org-qbittorrent-qBittorrent.md) · `org.qbittorrent.qBittorrent` — 仅迁出历史：dmg 签名被拒的核对
- [ ] [**Wine Staging**](org-winehq-wine-staging-wine.md) · `org.winehq.wine-staging.wine` — 仅迁出历史：「`.tar.xz` 解不开」的更正、两条线的版本
- [ ] [**XQuartz**](org-xquartz-X11.md) · `org.xquartz.X11` — 仅迁出历史：pkg 签名与 `Distribution` 的核对
- [ ] [**Zotero**](org-zotero-zotero.md) · `org.zotero.zotero` — 仅迁出历史：10.0 与 9.0.6 两次挂载核对、changelog 页结构实测
- [ ] [**BetterDisplay**](pro-betterdisplay-BetterDisplay.md) · `pro.betterdisplay.BetterDisplay` — 仅迁出历史：changelog 空壳页、`pre` release 与贡献者名单的计数
- [ ] [**Waku**](sh-waku.md) · `sh.waku` — 仅迁出历史：notes 文件的探测、GitHub releases 的条数
- [ ] [**Plex**](tv-plex-desktop.md) · `tv.plex.desktop` — 仅迁出历史：「cask 没有 livecheck」的更正、feed 的实测

## 非 app 文档

- [Awesome Mac 本批 10 个应用的验收结果和其余候选差异](../../verify/awesome-mac-20261230/README.md)
- [Issue #111 — Sparkle appcast channel population](issue-111-appcast-channel-population.md) ·
  一次性测量任务的产出，不是 app 审计。留在此目录是历史原因。
- [Setapp editions](com-setapp-managed.md) ·
  `-setapp` 副本这一类渠道的观测记录：包里没有 Sparkle、Setapp 公开目录、
  订阅状态、深链与 MCP。不是单个 app 的审计。

2026-11-14：[PKG helper VM 专项验证](../../verify/pkg-helper-coverage-20261114/README.md)——19 个可用身份；ToDesk / 向日葵 / ChatGPT Classic 保留原路径，非完整渠道审计。
