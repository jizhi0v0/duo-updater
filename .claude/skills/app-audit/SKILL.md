---
name: app-audit
description: >-
  Audit one app's full integration status in duo-updater — distribution sources,
  release channels, update detection, changelog, one-click install. If already
  integrated, output a structured report and persist it. If not, investigate the
  app's landscape and update mechanisms, stopping at every uncertain point to ask
  the user (who can assist with packet capture, plist inspection, etc.). Trigger
  phrases: "audit X", "what do we have for X", "how is X integrated", "add
  support for X", "can we detect updates for X", or naming an app when the intent
  is to understand or extend its coverage.
---

# App audit skill

Given **one app name** (or bundle ID), audit its full integration in duo-updater
and **persist the result** in `docs/app-audits/<bundle-id>.md`.

**"Onboarded" means three things, reported separately:** detection, one-click
install, and structured changelog (evidence rules in
[coverage-discovery](../coverage-discovery/SKILL.md) §「What "onboarded" means」).
When any of the three cannot be done, state which one and why.

- **Standalone CLI:** also check its row icon in `CLIToolIcon` and
  `Assets.xcassets/CLILogos` (vendor mark if suitable, else a specific SF
  Symbol) and verify the rendered icon in the CLI workbench.
  For one-click updates, verify the vendor's documented terminal command and
  its side effects against the upstream script or implementation. Trace what
  Workbench's **Update** invokes and record why the integration chose that
  route. Use `oneClick` for an offered update's documented terminal command.
  Never invent a `duo install` command for that field. For in-process updates
  from an official release archive, set `updatesFromReleaseArchive` and use
  `oneClick` for the optional terminal alternative. Leave it empty when the
  vendor's command is unavailable for that copy or has unacceptable side effects.
- **Nightly coverage:** for any implementation PR, monitoring or an evidenced
  gap is required in the **same PR** — read
  [nightly coverage acceptance](../fragile-recipe/references/nightly-coverage.md)
  first.

## The two orthogonal dimensions

Audit both axes independently; `UpdateChecker` runs `SourceStack.make` in fixed
order and the first answering source wins.

- **Axis 1 — Distribution source:** Sparkle (`SUFeedURL`), Homebrew cask
  (`auto_updates` casks fall through!), Mac App Store (`_MASReceipt`),
  TestFlight, JetBrains Toolbox, GitHub Releases (`GitHubReleaseRule`), Vendor
  endpoint (`VendorProbeRecipe`), MyGo (`MyGoUpdateConfig`). The same bundle ID
  can arrive through multiple sources (e.g. direct vs MAS).
- **Axis 2 — Release channel:** stable, beta, dev, canary, nightly, preview,
  ptb, alpha, esr.

| Pattern | Same bundle ID? | Mechanism | Example |
|---|---|---|---|
| **A. Independent installs** | No | Separate bundle IDs | Chrome `.canary` / `.beta` |
| **B. Same ID, preference-switched** | Yes | Preference swaps feed/endpoint | Fork, Surge, Rex |
| **C. Same ID, tag-filtered / keyed** | Yes | `<sparkle:channel>`, header, or licence | OrbStack, TablePlus, OBS |
| **D. Same ID, undetectable** | Yes | Server-side / no local artifact → **BLOCKED** | Slack Beta, Cursor nightly |

## Decision tree

1. **Installed locally?** Read bundle ID, versions, plist keys; if not, ask
   whether to search by name or fetch the official package.
2. **Search codebase for bundle ID (case-insensitive):**
   ```bash
   grep -rnF "<bundleID>" DuoUpdaterCore/Sources/ DuoUpdaterCore/Tests/ CHANNEL_COVERAGE_TODO.md docs/app-audits/
   brew info --cask "<cask-name>" 2>/dev/null
   ```
   - **Found → REPORT MODE:** re-check Phase 0½ (product sunset), verify nightly
     coverage, compile report (§ Report template).
   - **Not found → INVESTIGATE MODE** below.
3. **Persist the result** (§ Persisting audit results).

---

## § Not yet integrated — investigation workflow

**Core principle: stop and ask at every uncertain point.** The user can run
packet capture (Surge/Charles/mitmproxy) and inspect local state.

### Coverage checklist — settle every group of copies first

Before Phase 0, enumerate every installed-copy group and carry it into the
audit's **覆盖清单**. Each group is either covered by a rule or recorded as a
gap with a verified reason ("not checked", "out of scope", or "needs engine
change" are not valid reasons):

- **Every bundle ID:** inspect older releases' real `Info.plist` (not only the
  newest two) for pre-rename IDs (`BundleIDMigration`) and sibling editions.
- **Every release track:** prereleases, betas, nightlies, RCs. Never decide "not
  wired" alone — either wire it (including detection-only beta rules on shared
  IDs so `ReleaseChannel.detect` doesn't leave `.beta` copies silent), gate a
  nightly away from a beta binding, or ask the user.
- **Every version range & legacy feed:** check older builds from appcast items
  and git tags (including deleted releases) for missing `SUFeedURL`, HTTP vs
  HTTPS legacy feeds, DSA-only vs EdDSA keys, or older Team IDs.
- **Every licence / edition state:** licensed, never licensed, free/trial,
  expired. Never gate unlicensed copies as "unreadable licence".
- **Host floor:** DuoUpdater targets Apple Silicon Macs on macOS 15+
  (`App/project.yml`). Intel-only or pre-macOS-15 limits do not hold a rule back.
- **One-click is best-effort, never destructive:** gate another edition/major on
  the same ID (`OneClickGate`: `.installedVersion`, `.asarEntry`) so detection
  stays while one-click is withheld. Ad-hoc GitHub builds use
  `installTrust: .publishedDigestOnly` when its conditions hold.
- **Future-proof version pattern:** anchor (`^…$`), test against every
  non-prerelease tag (including two-part tags), the next major version, and an
  unflagged `-rc`/`-beta` tag. Never pin a major version just to exclude a
  sibling product (use asset pattern or negative lookahead instead).

### Phase 0: Identity & Phase 0½: Product Sunset

```bash
mdfind "kMDItemDisplayName == '<App Name>'" -onlyin / 2>/dev/null | head -5
mdls -name kMDItemCFBundleIdentifier -name kMDItemVersion "<path>"
defaults read "<path>/Contents/Info" SUFeedURL 2>/dev/null
codesign -dvvv "<path>" 2>&1 | grep "TeamIdentifier"
```

**Phase 0½ (Product Sunset):** check the vendor's own site/blog/README for
official end-of-life announcements ("sunset", "discontinued", "shutting down",
停止维护/停服). Only vendor pages count.
- **Announced end date:** add `sunsets:` (`ProductSunset`) in
  `Recipes/<family>.swift`, re-record goldens, add `## 产品终止（yyyy-MM-dd 记）`.
- **"No longer actively developed" with no end date:** note under 已知问题 only.

### Phase 1: Distribution sources

**1a-00. Open source? Read the repo FIRST.**
Check About/footer, `raw.githubusercontent.com/<owner>/<repo>/<branch>/…` in
`SUFeedURL`, or `gh search repos`. Enumerate the default branch **and** any
non-default feed branch (top-level first; only recurse with a filter and check
`.truncated`; quote `?ref=` in zsh). Read the release/appcast generator script —
record "settled from source: `<path>` on `<branch>`" instead of guessing.

**1a-0. Check generic sources before writing any recipe:**
```bash
swift run --package-path application-test feed-discover <path-to-.app/.dmg/.zip>
```

| Verdict | Action |
|---|---|
| `declared` (Sparkle) / `ADOPT` (Electron) | **STOP adding runtime recipes.** Continue changelog, channel, and nightly coverage checks. |
| `declared` (MyGo) | **STOP.** `MyGoUpdateSource` covers detection, one-click, and latest notes; register in `MyGoFeedCatalog` for `duo verify --mygo`. |
| `NEEDS BINDING` | Every Sparkle item is tagged and no `ChannelBinding` exists. Write a `ChannelBinding` (not a probe recipe). |
| `UNREADABLE` | `curl` the declared feed; a dead declared feed means generic Sparkle/MyGo answers nothing. |
| `ADOPT` (Sparkle) | Propose a `SparkleFeedCatalog` entry, not a probe recipe. |
| `review <blocker>` / `noKnownUpdater` | Continue to Phase 1a–3 and trace the app's own updater. |

**1a–1c. Systematic check & `auto_updates` trap:**
Check Sparkle, Homebrew (`brew search --cask`), MAS (`mas search`), GitHub, and
vendor site. A Homebrew cask with `auto_updates: true` returns `nil` in
`HomebrewCaskSource` — confirm another source answers or the app lands on
`unknown`. Check `Engine/SourceStack.swift` for exact priority order.

### Phase 2: Release channels

1. Check repo (1a-00), `brew search --cask`, vendor Beta/Canary/Nightly links,
   and GitHub prereleases.
2. Classify Pattern A/B/C/D. For same-bundle-ID channels, check
   `ReleaseChannel.detect()` hierarchy: Mozilla `RemotingName` → `KSChannelID` →
   bundle ID suffix → display name → version suffix (least reliable; confirm on
   a real bundle — feeds routinely strip suffixes or use a separate bundle ID).
3. If no bundle signal exists, look for an app preference (`ChannelBinding`).
   Read [references/channel-bindings.md](references/channel-bindings.md) for the
   binding roster and **mandatory Fail-Closed contract** before implementing or
   asking the user to flip the Settings toggle.
4. Check how the channel selects updates (feed-swap, channel-tag, header-keyed,
   separate endpoint) and whether release notes follow channel. If the official
   changelog renders in JavaScript, inspect the data request or frontend bundle
   and verify it returns macOS entries for the audited channel.

### Phase 3: Update detection

- **Sparkle:** inspect `<sparkle:channel>` tags (if EVERY item is tagged, a
  `ChannelBinding` is mandatory) and whether URL changes per channel.
- **GitHub Releases:** verify tag pattern, macOS asset naming, prerelease flags,
  and **`listPageSize`** — for non-stable tracks, check how many consecutive
  stable releases can push the latest prerelease down the list so
  `listPageSize` has safe headroom (Vorssaint).
- **Vendor endpoint:**
  - If Duo reports `unknown` or `feed-discover` returns `noKnownUpdater`, trace
    the app's own updater (bundled config, `app.asar`, framework strings, or
    executable URLs — e.g. Tauri updater manifest URL in the binary).
  - **HARD RULE — probe download button redirects before giving up:** when a
    vendor page omits version segments or exposes no JSON API, send a
    no-redirect `HEAD`/`GET` to every Apple Silicon / Universal download button
    and inspect the `302 Location` header before concluding no version source
    exists (i4Tools).
  - Check candidate responses against the real macOS package and channel;
    inspect the actual runtime update request when multiple candidates exist.
    Prefer: verified version API > versioned redirect > HTML scrape.

### Phase 3½: Two-package version scheme validation (MANDATORY)

Never trust Homebrew cask versions or website labels as ground truth. Read BOTH
version fields from **both an older real package AND the newest real package**
(`.agents/skills/coverage-discovery/scripts/check-bundle.sh --diff <old> <new>`):

```bash
defaults read "<path>/Contents/Info" CFBundleShortVersionString
defaults read "<path>/Contents/Info" CFBundleVersion
```

Check all four cases:
1. Matches `CFBundleShortVersionString` → default recipe.
2. Matches `CFBundleVersion` only → `versionIsBuild: true`.
3. **Old and new share the exact same `CFBundleVersion`** (e.g. Feishu fixed
   Chromium build, PixPin `9090`) → verify how `needsRestart`, running-app
   relaunch, and `BackupStore` / interrupted-install recovery tell old from new.
4. **Build number decreases across marketing versions or true version lives in
   an inner manifest** (Yuanbao repackages, CodeBuddy `product.json`, Feishu
   framework manifest) → verify comparison order and exact signed version check,
   or stop and ask if the endpoint cannot be matched cleanly.

### Phase 3¾: Real-bundle verification (HARD GATE)

A multi-channel or vendor/GitHub rule is **needs-verify**, not ✓, until
`channel-verify` runs green against real `.app`/`.dmg` bundles (`ditto -x -k` a
`.zip` first):

```bash
swift run --package-path application-test channel-verify "<path-to-.app-or-.dmg>" [--expect <channel>]
```

Record the evidence directly in the audit's **如何复验** section (never link to
the untracked `application-test/records/` directory).

### Phase 3⅞: Orthogonal updater capabilities

Answer every row in **3 separate columns** (Client capability from binary/source
≠ Server reality from live response ≠ Can we consume it?):

| Capability | Check |
|---|---|
| Delta / binary patch | `strings` on updater/Autoupdate (`BinaryDelta`/`bspatch`) vs whole live response scan for `diff`/`delta`/`patch` URLs |
| Per-device rollout | State explicitly in 一键安装 whether recipe reads track newest, public GA, or machine allocation (see [installer-safety.md](references/installer-safety.md)) |
| Arch / OS bounds | `curl <feed> \| grep -iE "minimumSystemVersion\|maximumSystemVersion\|LSMinimum\|macos"` + `PlistBuddy` on real `.app` (for wrapped iOS apps check `WrappedBundle/Info.plist` `MinimumOSVersion` — never compare iOS numbers against macOS). Note: `VendorProbeSource` does **not** honor Sparkle OS tags automatically; use `minimumSystemVersionPattern`/`maximumSystemVersionPattern` for moving bounds and `hostRequirement` only for static generation floors or `exactSystemMajor`. |
| Self-updater collision | Check in VM Round 2 whether the app's updater reverts or races duo |
| Parked full download | Column 1: updater source/strings (dir, completion record, digest); Column 2: VM Round 2 disk diff; Column 3: `SelfUpdaterStash` support |

### Phase 4: One-click install & changelog quality

Before wiring one-click, read:
- [references/installer-safety.md](references/installer-safety.md) — **signed
  package version consistency (`requiresExactPackageVersion`)**, published
  digest (`{version}` binding + real byte check), `.pkg` script safety,
  `>500 MB` unpack timeout, nested helpers, and available recipe fields.
- [references/vm-verification.md](references/vm-verification.md) — Apple Silicon
  VM two-round end-to-end verification SOP, proxy/network hygiene, clean-state
  downgrades, and signed Release build rules.

Record `channel-verify`'s verbatim `changelog pane` line in the audit's
**Changelog** section (distinguishing kept `headings [...]` from flattened
`headings []`, raw inline notes, web view, or none). Ask the user before adding
one-click if scope is ambiguous.

---

## § Pre-Review Self-Check (complete with evidence before review)

Before requesting review or opening a PR, verify every applicable item with
concrete evidence (not assumptions):

1. **Redirects checked:** if no version API was found, all arch download buttons
   were checked for `302 Location`.
2. **Two-package diff done:** ran `check-bundle.sh --diff <old> <new>` and
   settled Team ID continuity, arch changes, `SUFeedURL` changes, and identical
   or non-monotonic `CFBundleVersion`.
3. **Signed package version locked:** for rolling URLs, page-scraped links, or
   lag-prone enclosures, exact signed package version checking is enabled and
   tested against an older signed bundle (`packageVersionMismatch`).
4. **Digest bound & byte-verified:** any `checksumPattern` is bound to
   `{version}` or its own JSON object and verified against real downloaded bytes.
5. **Adversarial unit fixtures:** tests cover decoy/reordered entries
   (Windows/Intel/older/prerelease placed first), single-digit dates, and
   cross-series rejection — not only one happy-path response slice.
6. **Fail-closed channel binding:** unreadable, malformed, oversized, or timed-out
   preferences never fall back to `.stable`; Homebrew-only user choices stay
   respected.
7. **Legacy & multi-track groups settled:** old bundle IDs, legacy HTTP/DSA
   appcasts, older major/arch editions, and prerelease tracks are covered or
   documented with verified reasons.
8. **PKG scripts & archive size audited:** `.pkg` `preinstall`/`postinstall`
   scripts checked (no unsafe TCC/global edits); `>500 MB` archives verified
   within the 300s `ditto` unpack budget.
9. **One-click verification on final head:** for a new or changed one-click
   route, record separate closed-app and running-app results using the
   [VM SOP](references/vm-verification.md). For changes to a Workbench install
   path, verify the automatic relaunch preference with Update and record who
   reopened the app. For packages that restart a service, include upgrade-time
   process evidence.
   Also record `duo verify` and `duo verify-install --full` results. If a
   required round is missing or fails, keep `needs-real-machine` and leave
   the PR open. Detection-only and changelog-only changes do not need an
   install round when they leave the install route unchanged.
10. **Docs & goldens clean:** `make test` green, no `TODO(audit)` / `待主会话` /
    machine-state wording, and nightly monitoring registered in the same PR.

---

## § Report template

Copy verbatim — `scripts/check_app_audits.py` enforces **观测版本** and rejects
machine-inventory wording.

```markdown
# <App Name>

## 基本信息
- Bundle ID: `...`
- Team ID: `...`
- 观测版本: ...
- 自更新机制: Sparkle / Electron / Keystone / 自研 / 无

## 覆盖矩阵

> ✓ = 已接入  ○ = 可接入(未实现)  ✗ = 已调查不可行  — = 不适用

|              | Sparkle | Homebrew | MAS | GitHub | VendorProbe |
|--------------|---------|----------|-----|--------|-------------|
| **stable**   |         |          |     |        |             |
| **beta**     |         |          |     |        |             |
| **canary**   |         |          |     |        |             |

当前生效源（`UpdateChecker` 优先链中第一个应答的）: **...**

## 覆盖清单
- 各版本的 bundle id / Team: ...（较早的版本读真包，不读下载页）
- 其他轨: ...
- 版本范围、主机下限: ...（每组副本要么由规则覆盖，要么写成缺口并附上站得住的理由）

## Channel 详情

| Channel | Bundle ID | 独立/共享 | 检测信号 | 门控方式 | 状态 |
|---------|-----------|----------|---------|---------|------|
| stable  | ...       | 独立      | —       | —       | ✓    |
| beta    | ...       | 共享      | 偏好 X  | feed-swap | ○  |

## 更新检测
- 源: ...
- 端点: ...
- 注意事项: (版本方案陷阱、rollout、WAF 等)

## 按架构 / 按 OS 分轨
- 架构: universal / arm64 / 分架构资产；`LSMinimumSystemVersion`: ...

## 增量更新（delta / binary patch）
> 三栏分开写，每栏标证据来源。空着不如写「没查」。

| | 客户端能力 | 服务端实际下发 | 我们能否消费 |
|---|---|---|---|
| 结论 | 有/无/没查 | 有/无/没查 | 能/不能/没查 |
| 证据 | (binary strings / framework) | (真实响应，注明 date + 参数) | (哪条现成机制，或缺什么) |

- 格式: Sparkle binary delta / 厂商自有 / 未知
- 阻塞项: ...

## 已停放整包（自更新器下完、还没装的那份）
> 第 2 栏来自 Phase 4 第二轮的前后 diff，不来自源码。

| | 客户端会停放吗 | 本次实际停放了什么 | 我们能否直接拿来装 |
|---|---|---|---|
| 结论 | 会/不会/没查 | 有/无/没查 | 能（已接）/ ○ / 不能 / 没查 |
| 证据 | (源码 / asar / strings) | (路径、大小、记录文件、包内版本) | (`SelfUpdaterStash` 读哪种布局；端到端 `local stash hit`) |

- 记录文件与字段: ...（是否下载完成后才写、摘要算法与编码）
- 容器: zip / dmg / pkg / 解开的 .app；包根是不是 app 本身
- 两份副本会不会共用这个目录: ...

## Changelog
- 来源: Sparkle inline / recipe / WebView / 无
- 结构化: `channel-verify` 的 `changelog pane` 行原文
- 跟随 channel: 是/否
- Recipe 状态: 已有 / 需要 / 不需要

## 一键安装
- 状态: 支持 / 仅检测 / 需要验证
- 端到端: 分别记录退出状态与运行中的旧版 → 新版、入口、结果和证据链接；未跑注明原因
- 运行中行为: 记录旧进程退出、新进程启动及功能恢复；会重启服务的 PKG 同时记录安装与服务切换时序
- 格式: dmg/zip/pkg
- 校验: 摘要字段与格式、真实下载的哈希是否相等；是否启用签名包版本一致校验；不接就写原因
- **读的是**: 轨道最新 / 本机被分配 / 人人可手动下载的 GA  ← 必填
  - 若是「轨道最新」: 为什么这个 app 可以接受?
- 阻塞: ...

## 夜扫覆盖
- 监控入口与 recipe IDs: ...（注明覆盖哪些渠道 / 旧副本组）
- 实测: ...（命令、结果；只登记未跑检查要明说）
- 缺口: ...（私有 feed、公钥或包检查限制及证据；没有则写无）

## 已知问题
- ...

## 如何复验
（每个 ✓ 对应的命令：下载、`check-bundle.sh`、`channel-verify`）

## 建议下一步
1. ...
```

When recipe history is moved out of `Recipes/<family>.swift`, append
`## 历史与实测` paired with `// History: docs/app-audits/<family>.md#历史与实测`.

---

## § Persisting audit results & Handoff

- **Location:** `docs/app-audits/<primary-bundle-id-with-dashes>.md`. Update an
  existing doc rather than duplicating.
- **Index:** add a one-line row to `docs/app-audits/README.md` in the section
  matching its source (generic Sparkle `— S` stays in the Sparkle section).
- **Global ledgers:** update `CHANNEL_COVERAGE_TODO.md` (tracked); update local
  untracked boards (`docs/app-onboarding-status.md`, `docs/top50-coverage-todo.md`)
  only if present — never `git add -f`.
- **Handoff:** VendorProbe / Changelog → [fragile-recipe](../fragile-recipe/SKILL.md);
  GitHubReleaseRule → `Recipes/<family>.swift` + `AppRecipeIndex.all` (or
  `scaffold-github-rule.py`); ChannelBinding → `ChannelBinding.swift` +
  `<App>Channel.swift`. Any `Recipes/` edit requires re-recording goldens:
  ```sh
  DUO_RECORD_RECIPE_GOLDENS=1 swift test --package-path DuoUpdaterCore --filter RecipeGoldenTests
  ```

## Safety & public-repo red lines

1. Never guess a version endpoint or bundle ID — ask for packet capture / inspect
   the real bundle.
2. Never bypass cross-channel safety gates (same ID + undetectable channel =
   Pattern D, blocked).
3. A feed is not the app — confirm every multi-channel claim on a real bundle.
4. **Public repo red lines** (full guide in
   [references/public-repo-hygiene.md](references/public-repo-hygiene.md)):
   never write `/Users/<name>/…`, credentials/tokens/UUIDs, IPs/hostnames,
   local machine inventories (`已安装版本`, `本机已装`), or which channel a
   specific Mac runs.

## File map

- References: [channel-bindings.md](references/channel-bindings.md) ·
  [installer-safety.md](references/installer-safety.md) ·
  [vm-verification.md](references/vm-verification.md) ·
  [public-repo-hygiene.md](references/public-repo-hygiene.md)
- Sibling skills: [coverage-discovery](../coverage-discovery/SKILL.md) ·
  [fragile-recipe](../fragile-recipe/SKILL.md) ·
  [nightly-coverage](../fragile-recipe/references/nightly-coverage.md) ·
  [channel-discovery](../channel-discovery/SKILL.md)
- Core: `DuoUpdaterCore/Sources/DuoUpdaterCore/{Recipes/,Sources/,Engine/SourceStack.swift,Engine/UpdateChecker.swift,Models/ReleaseChannel.swift}`,
  `application-test/`, `CHANNEL_COVERAGE_TODO.md`, `docs/app-audits/`
