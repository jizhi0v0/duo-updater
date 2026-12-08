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

Given **one app name** (or bundle ID), produce a full picture of its integration
in duo-updater — or investigate what integration is possible — then **persist the
result** as a per-app document.

**"Onboarded" means three things, reported separately:** detection, one-click
install, and a structured changelog. When any of the three can't be done, state
which one and why, in the report and in the doc. Reporting what works and saying
nothing about the rest reads as "all done". The evidence each one needs is in
`.claude/skills/coverage-discovery/SKILL.md` §「What "onboarded" means」. For
many apps at once, use that skill; it dispatches this one per app.

For a standalone CLI, also check its row icon in `CLIToolIcon` and
`Assets.xcassets/CLILogos`. Use the vendor's published mark when suitable.
If one isn't available, choose an SF Symbol specific to the tool. Verify the
rendered icon in the CLI workbench along with the version and release notes.

For an app/channel/feed implementation, **nightly coverage or an evidenced gap
is also a completion requirement in the same PR**. For an audit-only request,
report its current status and hand off missing work. Read
[nightly coverage acceptance](../fragile-recipe/references/nightly-coverage.md) before choosing a
monitor, updating the inventory, or marking an integration complete.

## The two orthogonal dimensions

Every app sits at the intersection of two independent axes. The audit must cover
both; confusing them leads to wrong decisions.

### Axis 1: Distribution source (发布渠道) — WHERE the app comes from

How the user obtained the binary, and therefore how updates reach them:

| Source | Detection signal | Update mechanism |
|--------|-----------------|------------------|
| **Sparkle** (direct download) | `SUFeedURL` in Info.plist | Appcast XML; app can self-update |
| **Homebrew cask** | `brew list --cask` (unreliable — many direct-download apps also have a cask) | `brew upgrade`; but `auto_updates` casks self-update and brew just tracks |
| **Mac App Store** | `kMDItemAppStoreHasReceipt` / `_MASReceipt/receipt` | MAS native update; sandboxed |
| **TestFlight** | TestFlight container / receipt | TestFlight beta builds |
| **JetBrains Toolbox** | `.managed` marker / Toolbox manifest | Toolbox's own update pipeline |
| **GitHub Releases** | No plist signal; manually mapped via `GitHubReleaseRule` | Check releases API |
| **Vendor endpoint** | No plist signal; manually mapped via `VendorProbeRecipe` | Probe a vendor URL |

**The same bundle ID can arrive through multiple distribution sources.** A user
might install Firefox via direct download (has Sparkle) or via MAS (sandboxed,
no Sparkle). The app's bundle ID is `org.mozilla.firefox` either way, but the
update path differs completely.

`UpdateChecker` runs the sources `SourceStack.make` lists, in that order, and the
first that returns a version wins. The audit should document which source
actually answers and why.

### Axis 2: Release channel — WHICH quality track

The version maturity track the user is following:

| Channel | Examples |
|---------|---------|
| stable | Production release |
| beta | Chrome Beta, Firefox Beta, OrbStack Beta |
| dev | Chrome Dev, Warp Dev |
| canary | Chrome Canary, Discord Canary |
| nightly | Firefox Nightly, Element Nightly |
| preview | Warp Preview, VS Code Insiders |
| ptb | Discord PTB |
| alpha | HBuilderX Alpha |
| esr | Firefox ESR |

**The same bundle ID can serve multiple channels.** Fork stable and Fork beta
share `com.DanPristupov.Fork` — the channel is determined by a user preference,
not the bundle ID. OrbStack stable/beta/canary all share `dev.kdrag0n.MacVirt`.

This creates a 2D matrix per app:

```
                  distribution source
                  Sparkle  Homebrew  MAS  GitHub  Vendor
channel
  stable            ✓        ✓       ✓     —       —
  beta              ✓(feed2) —       —     —       —
  canary            —        —       —     —       —
```

The audit fills in this matrix.

### How the axes interact

The axes combine in four ways. Understanding which pattern an app follows is the
first question the audit answers:

| Pattern | Same bundle ID? | Distribution source changes? | Example |
|---------|-----------------|------------------------------|---------|
| **A. Independent installs** | No — each channel has its own bundle ID | Each has its own sources | Chrome: `com.google.Chrome` / `.canary` / `.beta` |
| **B. Same ID, preference-switched** | Yes | Source is the same, but feed/endpoint varies by channel | Fork: preference → different Sparkle feed |
| **C. Same ID, tag-filtered** | Yes | Same source, same feed; channel filters items | OrbStack: one appcast, `<sparkle:channel>` tags |
| **D. Same ID, undetectable** | Yes | No signal to distinguish | Ghostty tip, Cursor nightly → **BLOCKED** |

Pattern D is a dead end in the current architecture. Don't waste time on it —
document it and move on.

---

## Decision tree

```
1. Is the app installed locally?
   ├─ Yes → read bundle ID, version, plist keys
   └─ No  → ASK: "要我按 app 名搜索，还是你先装一个？"

2. Search the codebase for the bundle ID
   ├─ Found → REPORT MODE (§ Already integrated)
   └─ Not found → INVESTIGATE MODE (§ Not yet integrated)

3. Persist the result (§ Persisting audit results)
```

---

## § Already integrated — structured report

Search these locations for the bundle ID (case-insensitive):

```bash
# All Swift sources + tests
grep -rn "<bundleID>" DuoUpdaterCore/Sources/ --include="*.swift"
grep -rn "<bundleID>" DuoUpdaterCore/Tests/ --include="*.swift"
# Channel coverage doc
grep -n "<app name>\|<bundleID>" CHANNEL_COVERAGE_TODO.md
# Homebrew cask
brew info --cask "<cask-name>" 2>/dev/null
```

Re-check Phase 0½ (has the vendor announced the app's end?) on every audit.

Compile findings into the report template (§ Report template).

---

## § Not yet integrated — investigation workflow

**Core principle: stop and ask at every uncertain point.** The user has packet
capture tools and can inspect network traffic — leverage that.

### Coverage checklist — the groups of copies to settle first

Past onboardings passed `make test`, detected today's release, and still left
users out. The misses were whole groups of installed copies nobody listed, not
wrong code. List these groups before Phase 0, and carry the list into the
audit doc: each group is either covered by a rule or recorded as a gap with a
reason that holds. "Not checked" is not a recorded gap.

- **Every bundle id a user may still have.** Read the Info.plist of older
  releases, not only the newest two: the id the app shipped under before a
  rename, and other editions or apps built from the same repo, each under its
  own id.
- **Every release track.** Prereleases, betas or nightlies the vendor
  publishes, on their own bundle id or sharing the stable one. Find out how the
  app itself tells them apart (a plist value, the version string, the feed it
  declares) so each copy is served its own track. A channel binding steps
  aside for a copy `ReleaseChannel.detect` already calls nightly: Zettlr's
  nightly with the beta box ticked was bound to `.beta` and offered a
  downgrade until `ZettlrChannel` returned nil for it.
- **Every version range.** Older copies may lack the update feed newer ones
  declare (a feed inside new bundles never reaches old copies), or be signed by
  a different team. List the range from the appcast items and the git tags,
  not only from the releases still published: a build whose release was
  deleted is still installed somewhere (Loon's appcast listed 0.1 builds
  17–41 whose releases were gone). Check each in its package, or record it as
  a gap with its worst case.
- **Every licence state.** When a rule gates releases on a licence,
  subscription or account (Surge, TablePlus), list each state a copy can be
  in: licensed, never licensed, free or trial, expired. Say what the rule
  offers each. "The licence can't be read" covers a licensed copy whose
  record is missing, not a copy that never had one: TablePlus's first draft
  gated every unlicensed copy until it checked for `.licensemac`.
- **Our host floor, not the vendor's.** DuoUpdater only runs on the hosts
  `App/project.yml` allows (`ARCHS`, the macOS deployment target). A vendor
  minimum at or below that floor, or a problem only an Intel Mac would have, is
  no reason to hold a rule back.
- **One-click is best-effort.** The install-time gate (seal, bundle id, Team
  ID) refuses copies it can't vouch for. Wire one-click for the copies it
  serves and record which ones it refuses; don't drop it for everyone.
  Ad-hoc signing alone doesn't make an app detection-only: `installTrust:
  .publishedDigestOnly` covers it when the conditions on `InstallTrust` hold.
- **A gap needs a reason that holds.** Before recording a group as a gap,
  check the mechanisms the repository already has and write in the audit why
  each doesn't apply: `BundleIDMigration` for an old bundle id; `OneClickGate`
  (`.installedVersion(pattern:)`, `.asarEntry`) for another edition or major
  version on the same id, which keeps detection and withholds only one-click;
  `.publishedDigestOnly` for ad-hoc builds; a detection-only
  `GitHubReleaseRule` with `channel: .beta` and no `installAssetPattern` for
  beta copies on the stable bundle id that `ReleaseChannel.detect` reads as
  `.beta` (the stable rule refuses them, so without it they silently get no
  detection; Tropy, PicGo, Folo, massCode and Standard Notes all needed it);
  a bundle-id-scoped branch in
  `ReleaseChannel.detect` when only that bundle tells its tracks apart; a
  scan-time read of the executable (`Scan/BlenderBuildInfo.swift`) when only
  the binary does, its Info.plist being identical across tracks. A copy
  the rule would offer a wrong version, or one-click would replace with
  another edition, is never a gap: gate it first. Check every vendor fact in
  a gap's reason ("their own updater already moves them to the latest") in
  that version's source or release. "Needs an engine change" and "out of this
  PR's scope" are not reasons: the rule above needs none, and a
  `BundleIDMigration` entry is a table row (AFFiNE's `com.electron.affine`).
- **The version pattern must read the next release.** Run it on every
  non-prerelease tag the vendor has published (two-part ones too), on the next
  major version, and on an rc/beta tag the vendor forgets to flag. Anchor it
  (`^…$`) so `v1.3.0-rc.1` isn't read as `1.3.0`, and don't pin the major
  version to keep a sibling product out (`make test` fails a rule that can't
  read the next major). A rule that installs filters the sibling by asset
  name; a detection-only rule excludes the sibling's versions instead
  (`^v((?!1\.)[0-9]+(?:\.[0-9]+)+)$`), since an asset pattern turns on
  one-click.

### Phase 0: Identity

First **find** the app — don't assume `/Applications/`:

```bash
# Spotlight finds apps wherever they live (~/Applications, Toolbox dirs, Utilities…)
mdfind "kMDItemDisplayName == '<App Name>'" -onlyin / 2>/dev/null | head -5
# Or by bundle ID if known
mdfind "kMDItemCFBundleIdentifier == '<bundleID>'" 2>/dev/null | head -5
```

Then read identity fields from the actual path:

```bash
mdls -name kMDItemCFBundleIdentifier -name kMDItemVersion "<path>"
defaults read "<path>/Contents/Info" SUFeedURL 2>/dev/null
defaults read "<path>/Contents/Info" KSChannelID 2>/dev/null
codesign -dvvv "<path>" 2>&1 | grep "TeamIdentifier"
```

### Phase 0½: Has the vendor announced the app's end?

A feed that still serves releases says nothing about this: on 2026-10-23 arc.net
said "Arc is sunsetting on December 22, 2026", while Arc's stable feed still
served a current release and its cask was neither `deprecated` nor `disabled`.
Ask the vendor directly.

Read the vendor's own site, blog or announcement page, and for an open-source app
the repo (README top, archived flag, pinned issue). Look for "sunset",
"discontinued", "end of life", "no longer maintained", "shutting down", 停止维护,
停服. Only the vendor's own pages count; press coverage and forum posts don't.

- **An end date is announced** (the day the app can no longer be used):
  1. In `DuoUpdaterCore/Sources/DuoUpdaterCore/Recipes/<bundle-id>.swift`, add to
     the `AppRecipeSet`
     `sunsets: ["<bundleID>": ProductSunset(endDate: "yyyy-MM-dd", announcement: URL(string: "<vendor's announcement>")!)]`.
     `endDate` is the first day the app can no longer be used, per
     `ProductSunset`'s doc comment — check it there rather than trusting this line.
  2. Re-record the goldens:
     `DUO_RECORD_RECIPE_GOLDENS=1 swift test --package-path DuoUpdaterCore --filter RecipeGoldenTests`.
  3. In the audit doc, add `## 产品终止（yyyy-MM-dd 记）` after 基本信息, written like
     `docs/app-audits/company-thebrowser-Browser.md`: the announcement link, the
     dated steps the vendor lists, and what the feed and cask still say that day.
- **Only "no longer actively developed", no end date:** not a sunset. Record it
  in the audit doc's 已知问题 with the link and leave `sunsets` alone. When unsure
  which of the two it is, ask the user.

### Phase 1: Distribution sources — WHERE can users get this app?

**1a-00. FIRST OF ALL: is this app open source? If so, read the repo before
inferring anything else.**

Everything the rest of this phase (and Phase 2/3) spends effort *inferring* —
which feeds/tracks exist, how the channel is switched, how the version string
is built, how release-notes URLs are structured, whether a "prerelease" tag is
a real track — is exactly the kind of thing an open-source project states
outright in its own repo, as the Mac Mouse Fix example below does. Read the
repo first; only fall back to inference for what it doesn't answer.

Check in this order — stop at the first hit:
- the app's own About panel, or the vendor site's footer, for a "Source",
  "GitHub", or license link
- a Sparkle feed URL naming a GitHub raw address (see the box right below —
  this is often how it's found, not a separate check)
- `gh search repos "<app name>" --limit 5` as a last resort

⚠️ **A `raw.githubusercontent.com/<owner>/<repo>/<branch>/…` feed URL IS the
open-source signal, and it names the branch to enumerate — don't treat it as
just another download address:**

```bash
defaults read "<path>/Contents/Info" SUFeedURL
# e.g. https://raw.githubusercontent.com/noah-nuebling/mac-mouse-fix/update-feed/appcast.xml
#      owner=noah-nuebling  repo=mac-mouse-fix  branch=update-feed (NOT the default branch)
```

Once you have `<owner>/<repo>`, enumerate it — the default branch **and** any
non-default branch a feed URL points into — before inferring anything. Start
top-level; it usually answers:

```bash
gh api repos/<owner>/<repo> -q '.default_branch'
gh api "repos/<owner>/<repo>/git/trees/<default_branch>" -q '.tree[].path'
# and, separately, the branch a feed URL named:
gh api "repos/<owner>/<repo>/git/trees/<branch>" -q '.tree[].path'
```

Mac Mouse Fix: the top-level listing of
the `update-feed` branch is 21 entries, and that's already enough — it shows
`appcast.xml` **and** `appcast-pre.xml` side by side, plus a
`generate_releases.py` that writes both, settling the channel question
outright with no probing or guessing needed.

**Only go recursive if the top level doesn't answer** — a feed can live in a
subdirectory, and silently reporting "not there" from a top-level miss is
worse than the alternative. Don't print the whole tree: filter for what
you're looking for, and check `.truncated`, since a repo over Git's cap
(100,000 entries / 7MB) comes back with an incomplete listing that looks
complete unless you check for it. On this same repo, unconditional recursion
is the trap, not the fix: 21 top-level entries already had the answer, and
`?recursive=1` balloons that to 4028 entries — printing them all would burn
the next agent's context for nothing:

```bash
# Two calls on purpose: a filter that also swallows the flag is not a check.
gh api "repos/<owner>/<repo>/git/trees/<branch>?recursive=1" -q '.truncated'
gh api "repos/<owner>/<repo>/git/trees/<branch>?recursive=1" -q '.tree[].path' \
  | grep -Ei 'appcast|feed|release|\.xml$'
```

Read the script that builds the feed/release, not just its output, when the
directory listing alone doesn't say enough. **Quote the whole path — the
`?ref=` query breaks as an unquoted glob in zsh:**

```bash
gh api "repos/<owner>/<repo>/contents/<path-from-tree>?ref=<branch>" -q '.content' | base64 -d
```

**What this settles, so later steps consume it instead of re-deriving it:**

| What the repo tells you | What later steps would otherwise guess | Where to look |
|---|---|---|
| Which feeds/tracks exist | 1a-0 `feed-discover`, Phase 2a brew/vendor-page search | branch tree listing |
| How the channel is switched | Phase 2c (`KSChannelID`, bundle-id suffix, ASK the user) | the pref key / build flag in source |
| How the version string is built | Phase 3½ (probe vs. marketing vs. build number) | the release/build script |
| How release-notes URLs are structured | the changelog question under "declared" below | the same generator script |
| Whether a "prerelease" tag is a real track | Phase 2a "GitHub repo for prerelease tags" | the release workflow / tag script |

If the repo answers a row above, write "settled from source: `<path>` on
`<branch>`" in the audit doc for that row instead of the inferred language the
corresponding phase below would otherwise produce. Not open source, or the repo
doesn't say? Fall through to the rest of this phase as written.

**1a-0. Then: ask whether a generic source already covers it. Often it does.**

Three families need no per-app runtime recipe, because a generic source reads the
address out of the bundle itself — Sparkle (`SUFeedURL`), electron-builder
(`app-update.yml`) and MyGo (feed and key linked into the executable, read by
`MyGoUpdateConfig`):

```bash
swift run --package-path application-test feed-discover <path-to-.app/.dmg/.zip>
```

| Verdict | What it means | What to do |
|---------|---------------|------------|
| `declared` | Bundle names its own `SUFeedURL`, the feed answered, and either a `ChannelBinding` already exists for this id or the feed has a default (untagged) item; `SparkleAppcastSource` resolves it | **STOP adding runtime recipes.** Continue changelog, channel and nightly coverage acceptance (see below) |
| `NEEDS BINDING` | Bundle names its own `SUFeedURL`, but **every** item in it carries `<sparkle:channel>` and no `ChannelBinding` exists. The address resolves; the channel filter then admits nothing for an install the feed no longer lists | **Do not stop.** No recipe either: write a `ChannelBinding` whose resolver names the tag(s) in `sparkleChannelNames` (the `BetterDisplayChannel` route) |
| `UNREADABLE` | Bundle names its own `SUFeedURL`, but the feed answered with no appcast item (fetch failed, non-2xx, or nothing parsed) — nothing about it was checked. Reported even when a `ChannelBinding` exists: a tag-only binding (CodeEdit's) still reads exactly this address | **Do not stop.** Re-run; if it persists, `curl` the feed. A dead declared feed means `SparkleAppcastSource` resolves nothing for this app — unless its binding swaps in a different feed (Fork), in which case check that one instead |
| `ADOPT` (electron) | `app-update.yml` names a fetchable `*-mac.yml`; `ElectronManifestSource` covers it | **STOP adding runtime recipes**, unless you need a page/changelog link; still complete nightly coverage acceptance |
| `declared` (MyGo) | The executable links a MyGo feed and key, and `MyGoUpdateSource` resolved them — detection, one-click (`.tar.gz`, vendor signature, deltas) and the newest release's notes | **STOP.** No probe, no GitHub rule. Only a changelog *history* may need a recipe (the manifest carries one release's notes). An ad-hoc signed app installs through `InstallTrust.myGoSignatureOnly`, checked against the key in its own binary; it is not behind "Allow one-click updates for apps without a developer signature". Once audited, add the app to `MyGoFeedCatalog` (feed and key as feed-discover printed them) so `duo verify --mygo` sweeps it nightly |
| `UNREADABLE` (MyGo) | The executable links a MyGo feed, but it did not resolve to a complete release | **Do not stop.** `curl` the feed; for a `{version}` feed, the GitHub release list first |
| `ADOPT` (sparkle) | Address found in code and proved against the bundle | Propose a `SparkleFeedCatalog` entry, not a recipe |
| `review <blocker>` | The blocker names the reason | Continue the audit; the blocker tells you what to investigate |
| `noKnownUpdater` | No Sparkle, no electron-builder config, no MyGo feed | Continue the audit. Trace the app's own updater in Phase 3 |

**Skipping this step produces a dead recipe that looks alive.**
`SparkleAppcastSource` sits ahead of `VendorProbeSource`, so a `VendorProbeRecipe`
pointing at the address the bundle already declares in `SUFeedURL` never runs —
and from outside, a dead recipe and a working one look identical.

**When the verdict is `declared`, continue these checks:**

1. **changelog** — does the feed inline notes (`<description>` /
   `<sparkle:releaseNotesLink>` / `<markdownDescription>`)? If yes, nothing to do.
   If no, that is a `ChangelogRecipe` / `ChangelogCatalog` question, not a source one.
2. **channel** — does the feed carry `<sparkle:channel>` tags, or does the vendor
   publish one feed per track? See Phase "channels" below. ⚠️ A feed where EVERY
   item is tagged has no default channel, and a stable install then matches zero
   items (measured: OrbStack 7/7 tagged, ClaudeUsageMenuBar 20/20). With no
   `ChannelBinding`, `feed-discover` reports that shape as `NEEDS BINDING`. A feed
   it could not read is `UNREADABLE` whether or not a binding exists. Neither
   prints as `declared`.
   Seeing your installed build in the feed does not clear it: CodeEdit
   (2026-09-12) publishes one item per release, tagged `dev`, so the copy you
   just downloaded matches and an install one version behind matches nothing.

3. **nightly coverage** — follow [the acceptance checklist](../fragile-recipe/references/nightly-coverage.md).
   A working generic source still needs public runner inventory or an explicit gap.

Everything else — version parsing, download URL, EdDSA verification, release
history, OS floor — the generic source already does.

**1a. Check all possible sources systematically:**

| Check | Command / method |
|-------|-----------------|
| Sparkle feed? | `defaults read ".../Info" SUFeedURL` — if present, app has built-in auto-update |
| Homebrew cask? | `brew search --cask "<name>"` — also check `auto_updates` flag |
| Mac App Store? | `mas search "<name>"` or check `kMDItemAppStoreHasReceipt` |
| GitHub repo? | Already found in 1a-00? Use that. Otherwise search `github.com/<vendor>/<app>` for macOS release assets |
| Vendor download page? | Check official site for direct download |

**1b. For each source found, note:**
- Does it serve the same version as other sources?
- Are there source-specific quirks? (MAS may lag behind direct download)
- Which source answers first? The order is fixed in `Engine/SourceStack.swift`
  (`SourceStack.make`), not chosen per app: read it there. A source earlier in
  the list shadows every later one for the apps it matches.

**1c. The `auto_updates` trap:**
If the Homebrew cask has `auto_updates: true`, `HomebrewCaskSource` returns nil —
the app **falls through** to the next source in the priority chain. This means:
- Having a cask ≠ having detection. The cask is metadata, not an update channel.
- Confirm another source (Sparkle / GitHub / VendorProbe) answers,
  otherwise the app lands on "unknown".
- Check: `brew info --cask "<name>" | grep auto_updates`
- Common pattern: Electron apps self-update (`auto_updates: true`) but have no
  Sparkle feed — they need a `GitHubReleaseRule` or `VendorProbeRecipe` to be
  detected at all.

### Phase 2: Release channels — WHICH tracks exist?

**2a. Does the app ship multiple channels?**
- If 1a-00 already read the repo, start from what it found (branch tree,
  release script) instead of re-guessing from tag names below.
- `brew search --cask "<name>"` — look for `@beta`, `@nightly`, `@canary`
- Vendor's download page for "Beta", "Canary", "Nightly", "Insider" links
- GitHub repo for prerelease tags

**2b. Which pattern? (A/B/C/D from above)**

For each non-stable channel found:
- What is its bundle ID? Same or different from stable?
  - Different → Pattern A (independent installs, safe to support)
  - Same → continue to 2c

**2c. For same-bundle-ID channels:**
- If 1a-00 already found the pref key or build flag that switches channel in
  source, that outranks every signal below — it's the mechanism, not a proxy
  for it.
- Can we detect the channel? Apply the signal hierarchy `ReleaseChannel.detect()`
  uses, highest-priority first:
  0. **Mozilla `RemotingName`** from `Contents/Resources/application.ini`
     (`firefox-esr`, `thunderbird-beta`, …) — `AppScanner` reads it for
     `org.mozilla.*` apps; it's the ONLY reliable signal for Firefox/Thunderbird
     (see the box below). Add the equivalent if another vendor bakes the channel
     into a readable resource file.
  1. `KSChannelID` plist key
  2. Bundle ID suffix (`.canary`, `-preview`)
  3. Display name word boundary ("App Beta")
  4. Version string suffix (`b6`, `a1`, `esr`) — least reliable; an installed app
     may strip the suffix (Mozilla does), so never rely on it for same-bundle-id
     channels without confirming on a real bundle.
- If none match, the channel is not gone — it lives in the app's own preference,
  and a `ChannelBinding` reads it (Phase 2c½). Look for it before asking; the
  table there says where every binding so far found its key.
- If you cannot find it → **ASK**: "这个 app 有没有在设置里切 beta 的开关？能帮我在 app 里拨一下吗？"
  `defaults read <bundleID>` only covers the CFPreferences case.
- If truly undetectable → Pattern D, document as blocked

**Never decide "this track is not wired" on your own.** Seeing `-beta` / `-rc` /
`nightly` prereleases in the release list and then reporting the track as
"未接入" because the bundle looks like stable is the failure this rule exists
for (Cindy, 2026-10-07: the `enableBeta` file path was already in hand). Either
wire it or ask — and when you ask, the open track goes in the report as a gap,
not as a footnote.

**2c½. Where bindings have found the channel choice so far**

Search these shapes first. The storage is rarely where you expect: about half
are NOT CFPreferences.

- **Electron apps** keep it in their `userData` directory,
  `~/Library/Application Support/<name>/`.
- **That name can differ per edition of one app.** Cindy global uses
  `CindyGlobal/`, the CN edition uses `Cindy/`. Find the directory the RUNNING
  edition actually wrote to; never derive it from the app name.

| App (bundle id) | Where | Key → non-stable | Effect |
|---|---|---|---|
| DuoPaste `io.duopaste.daemon` | CFPrefs | `sparkleIncludePrereleases` true → beta | Sparkle channel tag |
| Fork `com.DanPristupov.Fork` | CFPrefs | `applicationUpdateChannel` Int, 1 = stable, else Develop | feed swap |
| Rex `com.superlogical.rex` | CFPrefs | `RexAppUpdateChannel` String, `preview` / `snapshot` | feed swap |
| Surge `com.nssurge.surge-mac` | `~/Library/Application Support/com.nssurge.surge-mac/KDDefaults.plist` | `IncludeBetaBuilds` true | feed swap |
| OrbStack `dev.kdrag0n.MacVirt` | CFPrefs | `updates_optinChannel` String (beta / canary) | selects VendorProbe recipe |
| TablePlus `com.tinyapp.TablePlus` | CFPrefs (lower-cased domain) | `ViewSetting.IsReceiveBetaBuild` true | header `X-Tiny-Beta-Update: true` |
| CleanShot `pl.maketheweb.cleanshotx` | CFPrefs | `activationKey` (entitlement, not a train) | licence-keyed feed |
| Tailscale `io.tailscale.ipn.macsys` | CFPrefs | `UnstableUpdatesEnabled` → unstable, `RCUpdatesEnabled` → rc | selects VendorProbe recipe |
| IINA `com.colliderli.iina` | CFPrefs | `receiveBetaUpdate` true | feed swap |
| Alfred `com.runningwithcrayons.Alfred` | `~/Library/Application Support/Alfred/Alfred.alfredpreferences/preferences/local/<hash>/update/prefs.plist` | `prereleases` true | selects VendorProbe recipe |
| BetterDisplay `pro.betterdisplay.BetterDisplay` | CFPrefs | `preReleaseChannel` → beta, `internalReleaseChannel` → unstable | custom Sparkle channel tags |
| CapCut `com.lemon.lvoverseas` | INI `~/Movies/CapCut/User Data/Config/{updateInfo,channel}` `[General]` (sandboxed app, file outside its container) | `joinBeta` true/1; else `tea_channel` = `capcutpc_beta` | selects VendorProbe recipe |
| CotEditor `com.coteditor.CotEditor` | container plist `~/Library/Containers/com.coteditor.CotEditor/Data/Library/Preferences/com.coteditor.CotEditor.plist` (needs FDA) | `checksUpdatesForBeta` true | selects GitHubReleaseRule |
| Windscribe `com.windscribe.client` | `~/Library/Preferences/com.windscribe.Windscribe2.plist` (file name ≠ bundle id) | `engineSettings`: base64 + SimpleCrypt + QDataStream Int, 1 beta / 2 guinea pig | selects VendorProbe recipe |
| super.engineering `com.zarifpour.superconductor` | JSON `~/.super.engineering/settings.json` (legacy `~/.superconductor/settings.json` as fallback) | `update_channel` ("nightly" or absent = nightly) | selects VendorProbe recipe |
| Mac Mouse Fix `com.nuebling.mac-mouse-fix` | `~/Library/Application Support/com.nuebling.mac-mouse-fix/config.plist` | `General.checkForPrereleases` true | feed swap |
| Cua Driver `com.trycua.driver` | plain text `~/.cua-driver/release-channel` | file contents "nightly" | selects GitHubReleaseRule |
| Cindy `com.xd.cindy` / `com.xd.cindycn` | JSON `~/Library/Application Support/{CindyGlobal,Cindy}/update-channel-settings.json` (Electron `userData`, per edition) | `enableBeta` true; absent → `orgDefaultEnableBeta` | selects GitHubReleaseRule |
| OBS `com.obsproject.obs-studio` | INI `~/Library/Application Support/obs-studio/global.ini` `[General]` | `UpdateBranch` = `beta`; `stable` → stable with the `stable` tag named; absent → nil (a prerelease build writes `beta` on first run) | Sparkle channel tag |
| iTerm2 `com.googlecode.iterm2` | CFPrefs | `CheckTestRelease` true → the bundle's own `SUFeedURLForTesting` (nil on a nightly build, whose feed keys are all the nightly feed) | feed swap, address from Info.plist (`ChannelBinding.bundleFeeds`) |
| MonitorControl `app.monitorcontrol.MonitorControl` | CFPrefs (no UI yet) | `isBetaChannel` true → beta; else nil | Sparkle channel tag |
| SwiftVM `com.swiftvm.app` | — (no preference: fixed per build; the bundle's own `SUFeedURL` via `bundleFeeds`) | `SUFeedURL` = `…/releases/download/beta-channel/appcast-beta.xml` → beta; else nil (the app itself keys on `-beta.` in its version) | Sparkle channel tag |
| AdGuard `com.adguard.mac.adguard` | — (no preference: fixed per build; the bundle's own Info.plist via `bundleStrings`) | `AGChannel` = `beta` → beta, `nightly` → nightly, `release` → stable; else nil | label only (each build declares its own untagged one-item feed) |
| VimR `com.qvacua.VimR` | CFPrefs, nested: the whole app state is one dict under key `"168"` | `use-snapshot-update-channel` true → snapshot (`.preview`) | feed swap (the bundle declares no `SUFeedURL`; both feeds from the binding) |
| Ghostty, CodeEdit, Osaurus | — (constant, no user preference) | — | fixed feed / fixed Sparkle tag |

**Confirm the write on the real app.** Have the toggle flipped in the real app (or flip it yourself if no
sign-in or terms prompt stands in the way), and read the file both ways:

- Cindy wrote `{"enableBeta": true}` when turned on.
- Turned off, it wrote `{"enableBeta": false}`. The file stayed.

The off state matters as much as the on state: "absent", "false" and "key
removed" resolve differently. Then run `channel-verify --check <id>` in both
states and see `detected channel` follow the toggle.

`ChannelBinding.swift` (`resolver(for:)`) is the source of truth for this list. When you add a
binding, add its row here.

> **⚠️ The vendor's version feed is NOT the installed app.** A channel's bundle id,
> app name, and version string as they appear in a vendor feed / product-details
> JSON / Homebrew cask routinely DIFFER from what the real installed bundle reports.
> Mozilla is the canonical trap (verified 2026-06-04, Thunderbird):
> - The feed's `…b3` / `…esr` suffixes are **stripped** from the installed app's
>   `CFBundleShortVersionString` (`152.0b3`→`152.0`, `140.11.1esr`→`140.11.1`), so
>   version-suffix detection silently fails for beta/esr — and an undetected ESR
>   install then matches the *stable* recipe and gets a cross-channel push.
> - Beta is a **separate bundle id** (`org.mozilla.thunderbirdbeta`), not the shared
>   one the feed implies.
> - The authoritative channel marker is `Contents/Resources/application.ini` →
>   `RemotingName` (`thunderbird-esr` / `-beta` / `-nightly` / `thunderbird`), baked
>   per-channel into every build, readable without launching.
>
> Never finalize same-bundle-id channel detection from a feed. Confirm it against a
> REAL bundle of that channel (Phase 3¾). This generalizes beyond Mozilla — treat
> any "shared bundle id + version suffix" claim as a hypothesis until a real bundle
> proves it.

**2d. How does the channel affect the update source?**
- Feed-swap: different URL per channel (Fork, Surge)
- Channel-tag: same feed, `<sparkle:channel>` filters items (OrbStack, DuoPaste)
- Header-keyed: same feed URL, HTTP header selects builds (TablePlus)
- Independent endpoint: completely separate probe per channel (Chrome, Discord)
- **ASK if unclear**: "你能帮我抓包看看切到 beta 后，app 请求的更新端点有什么变化吗？"

**2e. Does the changelog follow channel?**
- One changelog page covers all channels → one recipe, channel-agnostic
- Separate per-channel notes → need investigation
- If the official page renders release notes in JavaScript, inspect the data
  request or frontend bundle. Verify that the response contains the macOS
  entries for the audited channel.
- **ASK if unclear**: "beta/canary 有独立的 release notes 页面吗？"

### Phase 3: Update detection

For each (distribution source × channel) combination that we want to support:

**Sparkle:**
- Fetch the feed and inspect: does it have `<sparkle:channel>` tags? Multiple
  `<item>`s with different channels? Or is it channel-unaware?
- Is the feed URL stable or does it change by channel?

**GitHub Releases:**
- Is there a clear tag naming pattern? (`v1.2.3`, `release-1.2.3-beta1`)
- Are macOS assets consistently named?
- Are prereleases properly flagged?

**Vendor endpoint:**
- If Duo reports `unknown` or `feed-discover` finds no known updater, follow
  the app's own updater. Use the identified updater to find its configuration,
  bundled resources or executable URLs. For example, a Tauri updater may carry
  its manifest URL in the main executable.
- Check the candidate response against the real macOS package and release
  channel. If the app selects the endpoint at runtime or several candidates
  could answer, inspect its actual update request before choosing a source.
  Prefer a verified version API, then a versioned redirect, then HTML.
- **ASK if not found**: "我没找到公开的版本 API。你能帮我抓包看看这个 app 启动时的更新
  检查端点吗？"

**MAS / Homebrew:**
- These are mostly automatic — just confirm the app is listed

### Phase 3½: Version scheme validation (VendorProbe/GitHub)

If 1a-00 found the release/build script, read how it stamps the version before
guessing from probed strings below — an open-source build script usually states
outright whether the published number is the marketing string, the build
number, or a commit hash, which is exactly the ambiguity this phase exists to
resolve by trial and error.

**This step has caught real bugs in production (Office, OneDrive, Teams).** The
version a vendor endpoint returns may NOT match what the installed app reports.
Three version strings can all differ:

| Source | Example (Office) |
|--------|-----------------|
| Endpoint / pkg filename | `16.109.26053122` (= `CFBundleVersion`) |
| `CFBundleShortVersionString` | `16.109.3` (marketing version) |
| Homebrew cask version | `16.109.26053122` (copies the endpoint) |

If the probe extracts a build number but `UpdateChecker.evaluate` compares it to
the marketing version → **permanent phantom update** (`26053122 > 3` forever).

**Mandatory checks:**

```bash
# Read BOTH version fields from the installed app
defaults read "<path>/Contents/Info" CFBundleShortVersionString
defaults read "<path>/Contents/Info" CFBundleVersion
```

Then compare the probed version against both:
- Matches `CFBundleShortVersionString`? → normal recipe (default)
- Matches `CFBundleVersion` but not short? → needs `versionIsBuild: true`
- Matches neither? → the pattern is extracting the wrong number. **STOP.**
  - Can you adjust the regex to extract only the marketing-version portion?
    (OneDrive fix: regex captures first 3 segments of a 4-segment string)
  - If not → this endpoint is not safely usable. Ask the user.

**Do NOT trust `brew info --cask` version as ground truth.** Cask version often
copies the download URL version, which may be the build number, not what
`Info.plist` reports. Always verify against the real installed app.

### Phase 3¾: Strict on-machine verification (HARD GATE for multi-channel apps)

**A channel recipe is not ✓ until it has run green against a real bundle on this
machine.** Reasoning from a feed, a cask, or even build-source config is a
*hypothesis*; only a real bundle is proof. This step caught two shipped-broken
Thunderbird recipes that every prior reasoning step (and the existing code) missed.

The repo ships a harness — `application-test/` — that runs the PRODUCTION
`ReleaseChannel.detect()` + `VendorProbeSource` against a real `.app` or a `.dmg`
(mounted read-only, auto-detached — **verify without installing**):

```bash
swift run --package-path application-test channel-verify "<path-to-.app-or-.dmg>" [--expect <channel>]
```

It prints the real bundle id, real `CFBundleShortVersionString`, the detected
channel, and the live probe's from→to verdict. A `.zip` is neither: `ditto -x -k`
it and pass the `.app` (it otherwise stops on `cannot read …/Contents/Info.plist`).

**Tiered identity resolution — cheapest authoritative source first:**
1. Channel **installed** → read its bundle directly (`mdls`, `application.ini`).
2. Homebrew per-channel cask → app name + URL: `brew cat --cask <name>@<channel>`.
3. Vendor build/source config → bundle id without download (Mozilla
   `MOZ_MACBUNDLE_ID`; the `RemotingName` per-channel marker).
4. **Fallback (and the proof step):** download the channel's installer and let the
   harness mount+inspect it. Required when a not-installed channel *might* have an
   independent bundle id or a feed-vs-app version mismatch that the cheaper sources
   can't settle.

**When download/mount is REQUIRED vs. skippable:**
- Channels that genuinely **share** the installed bundle id (confirmed) and detect
  via an unambiguous signal → no separate download needed.
- Any channel with a **possibly-independent bundle id**, a **suffix-stripping feed**
  (Mozilla), or **no detection signal** → verify on a real bundle before
  marking the recipe ✓. Until then it's **needs-verify**, not ✓.

**Persist the evidence in the audit doc's own 「如何复验」 section** — the real
bundle id / version / channel marker / detected channel / probe verdict per channel.
That section is what backs a ✓.

Do **not** point at `application-test/records/`. It is untracked (a second,
drifting reference), and `scripts/check_app_audits.py` fails the build on any
audit that links to it. An
audit must carry its own evidence, not a path that resolves for one machine.

### Phase 3⅞: What else does the vendor's updater do?

Phases 1–3¾ all ask the same shape of question: *is there a feed we can read?*
When the answer is "no", it is easy to write the app up and stop. That is how a
whole capability goes missing — the audit is not wrong, it is **narrow**.

Ask the orthogonal question: **what does this app's own updater do that we could
consume, or that would break us if we ignored it?**

**Answer every row in three columns. Never collapse them.**

| | 客户端有这个能力? | 服务端现在真在发? | 我们能消费吗? |
|---|---|---|---|
| 增量 / 二进制补丁 | | | |
| 按设备灰度（同一个 key 因人而异）| | | |
| 按架构 / 按 OS 分轨 | | | |
| 自更新器会不会和我们抢 | | | |
| 已停放整包（自更新器下完、还没装的那份） | | | |

Column 1 is usually answered from **strings in the binary**. Column 2 requires
**hitting the real endpoint**. They are different claims, and a string is never
evidence for column 2.

This is not hypothetical. The CapCut audit's first draft said "the patch format
isn't Sparkle's, so consuming it would need new machinery" — both halves wrong,
both from inferring rather than opening the framework sitting in the bundle. The
same draft said a field was "absent from `update_reminder`" when that key could
never have lived there.

**按 OS 分轨 — how to actually check, and what to write down:**

The row above is the one most often answered from memory ("probably not") and
almost never from the response body. Two real cases, both found only after the
recipe had already shipped:

- **Little Snitch** (`sw-update.obdev.at/update-feeds/littlesnitch6.plist`): every
  entry carries `MinimumSystemVersion` **and** `MaximumSystemVersion`, the stable
  and nightly caps can differ (routing a newer macOS away from stable), and the
  cap moves between releases on its own. When a body states a window, the recipe
  reads it with `minimumSystemVersionPattern` / `maximumSystemVersionPattern` —
  never pins it in `hostRequirement`, which is for endpoints that state nothing.
- **WeChat** (`dldir1.qq.com/weixin/mac/mac-release.xml`): 7 items, 3 of them
  capped (`min12.0/max14.3`, `min14.3/max15.0`, `max10.10.6`). The SAME version is
  bucketed by OS into different artifacts, and one bucket carries no enclosure at
  all. The recipe reads it with a bare regex, so **those buckets are invisible to
  the code** — that part is durable, and it is the point of this section.

```bash
# Look for BOTH bounds. Do not grep only for the one you expect to find.
curl -sS "<feed>" | grep -iE "minimumSystemVersion|maximumSystemVersion|LSMinimum|depends_on|macos"
# And read the floor off the real artifact, which never lies. Mind the layout:
/usr/libexec/PlistBuddy -c 'Print :LSMinimumSystemVersion' "<downloaded>.app/Contents/Info.plist"
# An iPhone/iPad app running on Apple silicon has NO Contents/ — its plist is
# under Wrapper/<Inner>.app/ and it states an **iOS** floor in a different key.
# Reading the wrong path returns "Does Not Exist", which is not "no floor".
/usr/libexec/PlistBuddy -c 'Print :MinimumOSVersion' \
  "<downloaded>.app/$(readlink "<downloaded>.app/WrappedBundle")/Info.plist"
# Never compare that number against a macOS version — different namespaces, and
# it looks fine only while iOS 26 / macOS 26 happen to line up.
```

**Write the numbers into the audit doc, not just a yes/no.** A floor the app has
committed to for a whole generation belongs in `hostRequirement`; per-release
bounds must be read fresh from the feed every time and never frozen into the
recipe. If the feed buckets by OS, say explicitly WHICH bucket the recipe's
pattern lands on and WHY it cannot drift onto another one — an ordering argument
is not enough on its own, that is what `entryStartPattern` is for.

**Where the answer gets honoured, and where it does not:** `SparkleAppcastSource`
filters items on the bounds it parses, inside `usableItems` — **go read which
bounds it parses today** rather than trusting this line, the same way you would
for `VendorProbeRecipe`'s field list above. `VendorProbeSource` consults
**neither** bound, and that half does not drift: even when the endpoint is a
Sparkle appcast, a recipe reads it with regexes and nothing looks at a
`min`/`maxSystemVersion` anywhere. WeChat is exactly that case. Do not assume
"it's an appcast" means "the bounds are handled" — the source that reads it
decides that, not the format it is written in.

**Delta / binary patch — how to actually check:**

```bash
# 1. Client capability: does the app carry a patch applier at all?
strings -a "<app>/Contents/Frameworks/<vendor>.dylib" | grep -iE "delta|diffpatch|bspatch|hdiff"
# Sparkle apps: the applier is in the framework's Autoupdate, NOT the main binary
strings -a "<app>"/Contents/Frameworks/Sparkle.framework/Versions/*/Autoupdate \
  | grep -iE "BinaryDelta|SUBinaryDelta|bspatch|sparkle:deltaFrom"
plutil -p "<app>"/Contents/Frameworks/Sparkle.framework/Versions/*/Resources/Info.plist | grep Version

# 2. Server reality: does a real response actually carry a patch URL?
#    Do NOT grep for the key name you expect — scan the WHOLE body.
python3 - <<'PY'
import re; raw = open("body.json").read()
print(sorted(set(re.findall(r'"([a-z0-9_.]*(?:diff|delta|patch)[a-z0-9_.]*)"\s*:', raw, re.I))))
print(re.findall(r'"(https?://[^"]*\.(?:delta|patch|diff))"', raw) or "no patch URL")
PY
```

If it is a **Sparkle** binary delta, we already apply it: `DeltaApplier` ships
Sparkle's own `BinaryDelta`, and `VendorAppcastDeltas` pulls patches out of an
appcast's `<sparkle:deltas>`. So "can we consume it" is usually a *plumbing*
question — where does the patch URL come from — not a new-mechanism one.

**已停放整包 — how to actually check:**

An app whose own updater has finished a download, but not applied it, leaves the
whole release on disk. When it is the release duo is about to install,
`SelfUpdaterStash` copies those bytes instead of downloading them again. It only
reads layouts someone has taught it, so a layout nobody wrote down is never used.
Cindy is the case that slipped through: its 2026-10-07 audit recorded that the
updater had staged the hotfix (`updates/patch-info.json`) within 60 s, and nothing
asked whether we could use it.

- **Column 1 — where it parks, and what says the download finished.** Read the
  updater's source when the app is open source (Cindy: `writePatchInfo` in
  `updateService.ts`). Otherwise search `app.asar` or the binary for the file
  names. Write down four things: the directory, the record file and its fields,
  whether that record is written only after the download completed and was
  checked, and which digest it carries (algorithm and encoding), or that it
  carries none.
- **Column 2 — what is actually there.** This comes from the Phase 4 round 2
  diff below, not from column 1. Write down the path, the size, what the record
  says, and the version inside the archive. A file with no completion record
  beside it, or one much smaller than the vendor's package, is an abandoned
  download, not a parked one (Warp, 2026-10-15: 32% of the dmg, in a random temp
  directory).
- **Column 3 — can we use it.** Read `SelfUpdaterStash` for the layouts it reads
  today, rather than trusting a list here. If yours is one of them, column 3 is
  answered by the end-to-end run. If not, record it as ○ and, under 建议下一步,
  give the four column-1 facts plus the container. A new layout is a Swift change,
  not a recipe field: it needs a completion record, an archive whose root `.app`
  is the app itself, and an answer to "do two installed copies share this
  directory?". Containers other than zip, and installer wrappers, are covered in
  `docs/engine-notes/self-updater-stash.md` §4. Don't write "不能" because the
  container is a dmg; write what the record and the container are.

**Two traps that produced false "no" answers:**

- **Log format strings are column 1, never column 2.** `cfg.diff_url=%s` in a
  binary means the client can print that field. It says nothing about whether any
  server populates it.
- **Check the container before declaring a key absent.** A key spelled
  `diff_update.enable` in the binary may be a top-level `diff_update` OBJECT in
  the JSON. Confirm whether the schema is flat or nested (`[k for k in obj if "."
  in k]`) before reporting "not there".

**A pinned request parameter can silently foreclose this.** If the recipe pins a
version/id in the query, ask what that pin costs beyond the field you pinned it
for: patches are typically keyed *from* a version *to* a version, so a pinned
fake version can never match a patch mapping. Record the cost even when it is
zero today.

#### HARD RULE: say which of the two things the recipe reads

For every recipe, answer in writing:

> Does this read **the newest build published on the track**, or **the build this
> machine has been allocated**?

They are not the same thing whenever a vendor stages a rollout, and the
difference is invisible in every downstream check: the version resolves, the URL
resolves, the download is a real notarized build from the same vendor with the
same Team ID, so the signature gate passes too.

Reading "newest on the track" is allowed, but it is never the default and it
must be argued in the audit — it means one-click installs a build the vendor has
not allocated to this machine. Say what makes it acceptable for this app.

What the registry looks like today, as the calibration:

| App | What the recipe reads | Ahead of allocation? |
|---|---|---|
| ChatGPT | the track `plan_type` names | no — precise |
| Claude `/latest` | the public GA build, downloadable by hand | no |
| Claude `squirrel/update?device_id=` | the build allocated to this machine | no |
| CapCut beta | the newest build on the beta track | **yes** |

Note what makes Claude's GA endpoint safe and does NOT transfer: that build is
one the user could fetch manually from the vendor's own download page. Where the
vendor publishes no manual route to the build (CapCut's site serves only the
stable stub), "it's public if you know the URL" is not the same argument.

If you find yourself citing another app as precedent, open that recipe and read
its comment first — the two Claude endpoints are safe for reasons that look like
"we take the newest" from a distance and are not.

### Reference: what a recipe can already express

An audit that does not know a field exists will report the situation it covers as
"not supported". Check this list before writing 「不可行」— it is derived from
`VendorProbeRecipe`'s initializer, so verify against the source if it looks stale.

| Field | Use it when |
|---|---|
| `versionIsBuild` | the endpoint's version matches `CFBundleVersion`, not the marketing string |
| `displayVersionPattern` | the compared value is an ugly build id and there is a human one to show |
| `publishedAtPattern` | the entry states its own release date (Release Log gets an exact time) |
| `minimumSystemVersionPattern` / `maximumSystemVersionPattern` | the entry states the macOS window this release is for — read per release, Sparkle's predicates; outside it the row says the vendor refused this macOS (an amber mark, not red, no Retry) unless another source answers |
| `selectHighest` | the feed lists many releases and document order is not newest-first |
| `entryStartPattern` | multi-entry feed: slice it so version/URL/date all come from ONE entry |
| `channel` | this endpoint serves a non-stable track (source refuses cross-channel) |
| `variant` | one channel legitimately has more than one endpoint worth asking |
| `hostRequirement` | the build only runs on some Macs (arch / OS floor) — **detection half**. A STATIC per-generation floor only; a bound that moves release to release must be read from the feed instead, never frozen here |
| `buildLineage` | the version is a commit hash (no order of its own) and the vendor publishes its release history: the engine orders by position there instead of `VersionComparator`, which on hashes is a coin flip. See `BuildLineage` |
| `buildNamespace` | with `versionIsBuild`: the published build id is the vendor's own (Mozilla's `application.ini` `BuildID`), not `CFBundleVersion` |
| `headBuildPattern` | the endpoint names only the NEWEST build of a track, by a commit, while the marketing version stays frozen across builds (Blender's builder: every 5.3 alpha is "5.3.0"). Ordered by `BuildLineage.head`; the installed commit comes from a scan (`BlenderBuildInfo`) |
| `transientBodyPattern` | the vendor sometimes answers with its own error envelope under a success status: reported as transient, not as a broken recipe |
| `trackClosedPattern` | the body can say, in the vendor's words, that this track has no current build |
| `installedVersionPattern` | the recipe applies only to installed copies whose marketing version matches (a new major is a separate, often paid, product rather than the next version) |
| `identities` (`ProbeIdentity`) | the endpoint only answers for a machine id the app already wrote to disk |
| `track` (`RolloutTrack`) | one URL, several vendor-assigned tracks, picked by a request-borne value |
| `requestBody` | the service answers nothing to a GET (Omaha-style) |
| `requestHeaders` | a WAF needs a Referer, or rejects the default browser-ish UA |
| `followRedirects: false` | the endpoint 302s to a huge binary and the version is in `Location` |
| `install` + `ChannelProofRegistry` | one-click; a NON-STABLE channel install **requires** a proof entry |
| `install.checksumPattern` + `checksumFormat` | the body publishes a digest of the download (hex SHA-256 or base64 SHA-512) and a real download matched it (Phase 4, "Published digest") |

On the GitHub side, `GitHubReleaseRule.assetVersionPattern` covers a vendor that
respins under an old tag with a NEW version in the bundle and the filename
(Shotcut: tag `v26.9.27` also carries `shotcut-macos-26.9.28.dmg`): the offered
version is read off the asset the rule installs, not the tag.

Adjacent machinery an audit should also weigh: `DeltaApplier` (applies Sparkle
binary patches, and MyGo's through `MyGoDelta`), `VendorAppcastDeltas` (pulls
them out of an appcast), `MyGoUpdateSource` (any MyGo app, from the feed and key
in its binary — a MyGo app never needs a probe; see `MyGoUpdateConfig`),
`RecipeSanity` (flags a version that appears verbatim in the request URL, a
feed that reads behind the installed copy, and — via `duo verify` — a `*-mac.yml`
recipe whose bare address answers a different version than the same address with
electron-updater's `noCache` query, i.e. a CDN edge copy shadowing the origin).

### Phase 4: One-click install feasibility

Only after detection is confirmed. For each supported channel:
- Stable download URL?
- Format? (.dmg / .zip / .pkg / .tar.gz)
- Same Team ID as installed copy? Check the **previous** release's package too,
  not just the newest one. `SignatureVerifier` requires an exact Team match. A
  vendor that changed Team between releases makes every older copy's one-click
  fail safely (OpenInTerminal: `Q33U8R4U57` at 2.3.8, `C8VX3ZLX5U` at 2.3.9).
  Say so in the doc; the update still shows, but the user has to update by hand
  once.
- Nested apps under `Contents/Library/LoginItems` or `Contents/Helpers`?
  `.claude/skills/coverage-discovery/scripts/check-bundle.sh <package>` lists
  them with `LSUIElement` / `LSBackgroundOnly`. A resident helper keeps running
  the replaced code after a swap, and `AppRestarter` only restarts `.regular`
  nested apps. So read what the helper does before allowing one-click. If a
  stale login-item agent is shown to break on a real machine, the recipe can
  name it in `loginItemAgentRestarts`: the engine ends it after the swap and
  launchd starts it from the new bundle (Secretive's `SecretAgent`, the
  resident SSH agent). OpenInTerminal's `LSBackgroundOnly` launcher exits right after it
  starts the app, so it is fine.
- Authentication or special headers needed?
- Does the body publish a digest of the download? Wire it, but only after a
  real byte check. See "Published digest" below.

**Published digest.** Scan the whole probe body for `sha256`, `sha256hash`,
`sha512`, `hash_sha256`, `checksum`, `Hash`. A body that names a SHA-256 (hex)
or SHA-512 (base64) of the download gets `checksumPattern` plus
`checksumFormat` (`.sha256Hex` or the default `.sha512Base64`).
`VendorInstaller` checks it before unpacking, on top of the Team-ID gate.

- **Download the exact file the install URL pattern resolves and hash it
  before wiring.** The field name doesn't tell you which file it describes.
  All of these were measured on real downloads:
  - Signal: the CDN staples the dmg after electron-builder hashed it (+2563
    bytes), so the feed's `sha512` never matches.
  - Granola: the manifest's `sha512` is the zip's, but one-click installs the
    dmg.
  - WorkBuddy: `sha256hash` sits next to a `.zip` URL but is the `.dmg`'s
    digest.

  A mismatch means don't wire it. Write the finding, with both digests and
  sizes, into the audit's 一键安装 section so the next audit doesn't redo it.
- **Pair the digest with the file the URL pattern reads**, not the first
  digest in the body. Multi-entry bodies (several arches, dmg next to zip,
  delta packages, Linux blocks, older releases) need the tempered pattern
  from `org-gimp-gimp.swift` / `com-google-GeminiMacOS.swift`:
  `\A(?:(?!<file>)[\s\S])*?\{(?=[^{}]*<file>)[^{}]*?"<key>"\s*:\s*"([0-9a-f]{64})"`.
  It binds to the object holding the first matching file, whatever the key
  order. When that object has no digest it reads nil rather than a
  neighbour's or an older release's. A flat single-object body (the VS Code
  update API) needs only a plain pattern.
- **Use one capture group.** `extractVersion` joins several groups with `.`,
  so a back-reference group turns the digest into `<hex>.<filename>`.
- **The URL must come from the same body.** A `.redirect` install source
  resolves at install time and can point at a newer build than the digest
  the check read. VS Code Insiders ships daily, so its install source moved
  to `.bodyPattern` on the body's commit-pinned `url` for this reason.
- **When the pattern matches nothing**, the install goes ahead on the Team-ID
  gate alone. `duo verify` reports `checksumPatternNoMatch`. A local stash
  skips the check.
- **Formats.** Only hex SHA-256 and base64 SHA-512 are supported; hex SHA-512
  (Mozilla), MD5 and SHA-1 are not. Hex comparison ignores case (Edge's `Hash`
  is uppercase).
- **GitHub releases need nothing per rule.** Every installable rule passes
  the asset's `digest` on. Assets without one (uploaded before
  GitHub added digests in June 2025) install as before.
- **Evidence for the audit:** the download's `shasum` equals the captured
  digest. Then run a temporary test: real recipe through
  `VendorProbeSource.probeDiagnostic`, then `VendorInstaller.verifySHA256` on
  the downloaded file, then a copy with one flipped byte throws
  `checksumMismatch`. Delete the test afterwards.

A one-click route is proven by an end-to-end run: install the previous
release, then `duo install --yes`. Run it serially, never from a parallel
agent, following `coverage-discovery` Phase 5 (it needs a permission rule the
user adds).

**This run is pre-authorized. Don't ask before doing it.** Installing an older
release of the audited app into `/Applications`, launching it, running
`duo install` / `duo restart` against it, and quitting it are all part of the
audit. Still ask before anything outside that: a password or license prompt,
signing in, sending data to the vendor beyond the app's own update check, or removing
data the app didn't just create. Two rounds, in order:

1. **Not running.** `ditto` the previous release into `/Applications`, don't
   launch it, then run `duo check <app>` and `duo install <app> --yes --json`.
   Record `outcome` and time, then short/build version, inode change,
   `codesign --verify --deep --strict`, `spctl -a -vv`, and Team ID. Also run
   `diff -r` against the vendor's bundle and check `duo backups`.
2. **Running, with the app's own updater armed.** Reinstall the previous
   release and launch it. Let its updater stage something (a `.zip` sitting
   under its staging directory means the download is still in progress). Then
   run `duo install`, then `duo restart <app>` (it takes no flags). Poll the
   on-disk version for ~10 s afterwards. A swap that went in and then got
   reverted, or "restarted" with the disk going back to an older version, is
   the self-updater collision. Note it in the audit's 已知问题. Make the staged
   build *older* than the one duo installs, or the collision is invisible
   (same version back in). The vendor's own test hook usually lets you do that
   (magpie: `MAGPIE_UPDATE_FEED` pointed at a local feed that names an older
   real release).

   **Diff what the launch left on disk.** This is column 2 of the
   已停放整包 row in Phase 3⅞, and this round is the only time the audit sees
   it. Take a timestamp before launching. Once the updater has staged
   something, list what is new:

   ```bash
   T0=$(date +%s)   # before launching
   # … launch, let the updater stage …
   find ~/Library/Caches ~/Library/"Application Support" ~/Library/Containers \
     -type f -size +8M -newermt "@$T0" 2>/dev/null
   ls -la "<dir of each hit>"   # the record file sits beside the archive
   ```

   Databases and logs that grew during the launch show up too; skip them.

   For each hit, write down the path, the size against the vendor's package,
   the record file and its fields, and the version inside the archive. An
   updater that applies on idle or on next launch may consume the file before
   you look. Cindy applies a ready patch at its next launch whatever its
   settings say; only its background idle path checks auto-relaunch-on-idle.
   So quit the app as soon as the record appears, and don't launch it again
   until column 2 and the `duo install` check below are done. Quitting is not
   always fast enough: when Cindy's startup check finishes the download while
   its splash is still up, it relaunches about 1.5 s later, applies the patch,
   and deletes it. If the diff shows nothing, read the app's own log for a
   completed download before writing 无 in column 2. A hit with
   the same version as the release duo installs is useful here: if `SelfUpdaterStash` reads that layout,
   `duo install` should log `local stash hit` and report `bytesDownloaded: 0`.
   Run that before staging an older build for the collision check.

Before either round, run `make cli`. `duo` at `~/.local/bin` is whatever was
last built and won't have the recipe you just wrote. Leave the machine on the
newest release with the app not running, stop anything you served, and say in
the report that the app is still installed.

**Changelog quality.** `channel-verify` prints a `changelog pane` line: what the
workbench pane shows, in its order (recipe → source's structured log → raw
inline notes → web page → none), with the newest entry's item count, kept
headings and first items when it is structured. `headings []` with a heading's
text among the items means the headings were flattened. Put what it says into
the doc's Changelog section. "Sparkle inline" alone doesn't say what the pane
renders, and neither does the winning source (Fork: Sparkle wins, the recipe is
shown). Details: `coverage-discovery` Phase 5.

**ASK before implementing**: "检测可以做，要不要也加一键安装？"

---

## § Report template

Use this structure for both reporting and persisting. The 2D matrix is the
centerpiece — it shows at a glance what's covered and what's not.

⚠️ **Copy the block below verbatim, including 「观测版本」.** `check_app_audits.py`
enforces that wording and fails the build on the alternative that names the
machine instead of the observation — along with anything else stating what some
Mac does or does not have. An audit records what was seen at an endpoint and in a
bundle; where that bundle came from is not the audit's subject. The rule lives in
that script's `BANNED` table with its reasoning; read it there rather than
restating the rejected phrasings here, because a doc that quotes them fails the
same check.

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
- 结构化: `channel-verify` 的 `changelog pane` 行原文（recipe / source structured + 分节保留或被压平 / raw / web page / none）
- 跟随 channel: 是/否
- Recipe 状态: 已有 / 需要 / 不需要

## 一键安装
- 状态: 支持 / 仅检测 / 需要验证
- 端到端: `duo install` 从上一版装到最新版的结果；没跑就写「未跑」及原因
- 格式: dmg/zip/pkg
- 校验: 摘要字段与格式、真实下载的哈希是否相等；不接就写原因（没发 / 描述的是别的文件 / 格式不支持）
- **读的是**: 轨道最新 / 本机被分配 / 人人可手动下载的 GA  ← 必填,见 Phase 3⅞
  - 若是「轨道最新」: 为什么这个 app 可以接受? (一键会装厂商还没分配给这台机器的构建)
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

When the app's recipe family has moved history, the audit ends with `## 历史与实测`,
which holds dated measurements, incidents and rejected approaches
(`docs/app-audits/README.md` §「从 recipe 注释迁出的历史」). The heading and the
`// History:` pointer in `Recipes/<family>.swift` come as a pair:
`check_app_audits.py` fails a heading no pointer points at, and a pointer whose
doc has no such heading.

---

## § Persisting audit results

Every audit produces a document. This keeps documentation in sync with code.

**Location**: `docs/app-audits/<bundleID>.md`
(Use the primary/stable bundle ID as the filename, dots replaced with dashes:
`com.google.Chrome` → `com-google-Chrome.md`)

> ⚠️ **This directory is TRACKED and the repo is PUBLIC.** `/docs/` is otherwise
> gitignored — `app-audits/` is the one subtree re-included, because these are the
> reasoning behind the recipe registries and belong next to the code. Everything
> you write here gets pushed. See § Writing for a public repo before you write a
> line; it is not a review step you do at the end, because a rewrite after pushing
> does not reliably un-publish (GitHub keeps pushed commits reachable by SHA, and
> anyone who cloned already has them).

**When to write:**
- REPORT MODE: write/update the doc at the end of the audit
- INVESTIGATE MODE: write the doc once the investigation reaches a conclusion
  (even if the conclusion is "blocked" or "needs more info from user")

**When to update:**
- After any integration change (new recipe, new channel, fix)
- The skill should check if a doc exists and update it, not create a duplicate
- A recipe change that comes with measurements: append them under `## 历史与实测`
  in the **family's** doc (`<family>` = the recipe filename; one family, one doc)
  and keep only the contract in the comment

**Index**: maintain `docs/app-audits/README.md` as a one-line-per-app index:
```markdown
- [Chrome](com-google-Chrome.md) — 4 channels, VendorProbe, one-click ✓
- [Firefox](org-mozilla-firefox.md) — 5 channels, Sparkle+MAS, detection only
```

Put the line in the README **section that matches how the app is covered**
(`## Single-channel — GitHub Releases`, `## Sparkle-covered …`, …), not next to
whatever line you added last. `AppAuditCoverageTests.genericSparkleIndexRowsStayInTheSparkleSection`
fails a generic-Sparkle row (`— S`) placed anywhere else.

### Relationship to existing tracking docs

There are three **global-view** documents; per-app audit docs are the
**deep-dive per app**. They serve different purposes and must stay in sync.

⚠️ **Only one of the three is in the repository.** `.gitignore` excludes `/docs/*`
(everything under `docs/` except `app-audits/` and the files it re-includes),
because those notes record which apps are installed on one machine. So the two
marked *local* below exist only on the machine that keeps them — a fresh clone,
CI, or a subagent in another checkout will not find them. Update them if they
are present where you are running; never `git add -f` them.

| Document | Scope | Role |
|----------|-------|------|
| `docs/app-audits/<id>.md` | Single app, full depth | **Source of truth** for one app's integration |
| `docs/app-onboarding-status.md` (*local*) | All apps, one line each | Done / Skipped / TODO status board |
| `CHANNEL_COVERAGE_TODO.md` | All apps, channel gaps | Which channels are missing and why |
| `docs/top50-coverage-todo.md` (*local*) | Top-50 apps, progress | Priority tracking |

**After completing an audit, also update the relevant global docs:**
- If a new app is integrated → add it to `app-onboarding-status.md` § Done (if that local file exists)
- If an app is investigated and skipped → add it to § Skipped (with reason)
- If channel gaps are found → update `CHANNEL_COVERAGE_TODO.md`
- If a previously-TODO app is now done → move it in the global doc

---

## § Handoff — what to do after the audit

The audit produces a report; implementation is a separate step. The report's
"建议下一步" section should give **concrete handoff instructions**, not vague
suggestions. Use this decision table:

| Finding | Action | How |
|---------|--------|-----|
| Needs VendorProbe recipe | → `/fragile-recipe <app>` (VendorProbe path) | Pass the endpoint URL, version pattern, and channel from the audit |
| Needs ChangelogRecipe | → `/fragile-recipe <app>` (Changelog path) | Pass the changelog URL and markup structure from the audit |
| Needs GitHubReleaseRule | → Edit the family's file under `Recipes/` directly | Add the rule to its `githubRules:` with owner/repo/pattern/channel (new family: also a line in `AppRecipeIndex.all`; for a single stable rule, `.claude/skills/coverage-discovery/scripts/scaffold-github-rule.py <owner/repo> --package <asset>` drafts both plus the audit doc and README row), then re-record goldens (below) |
| Needs ChannelBinding | → Edit `ChannelBinding.swift` + new `<App>Channel.swift` | Create resolver, add to switch, add tests |
| Needs channel added to existing probe | → Edit the family's file under `Recipes/` | Duplicate the stable recipe in its `probes:`, change channel + endpoint, then re-record goldens (below) |
| Blocked (same ID, undetectable) | → Update `CHANNEL_COVERAGE_TODO.md` §3 | Document the reason; no code change |
| Already functionally covered | → Check nightly acceptance, then update the audit | Missing monitoring becomes an explicit handoff or part of the authorized implementation PR |

Any edit to a family file under `Recipes/` (or to `AppRecipeIndex.all`) changes
what `RecipeGoldenTests` expects. Re-record the goldens from the repository root
and commit the diff with the recipe; the recording run fails on purpose, so rerun
without the variable to see it pass (the `/fragile-recipe` path does this in its
step 7):

```sh
DUO_RECORD_RECIPE_GOLDENS=1 swift test --package-path DuoUpdaterCore --filter RecipeGoldenTests
```

**Example handoff text in the report:**

```markdown
## 建议下一步
1. 加 stable 检测: `/fragile-recipe Notion` (VendorProbe,
   endpoint `https://www.notion.so/api/v3/...`, pattern `"version":"(\d+\.\d+\.\d+)"`)
2. 加 changelog: `/fragile-recipe Notion` (ChangelogRecipe,
   source `https://www.notion.so/releases`, entry markup `<div class="release">`)
3. beta channel: BLOCKED — 同 bundle ID `notion.id`, 应用内 opt-in, 无检测信号
   → 更新 CHANNEL_COVERAGE_TODO.md §3
```

---

## Safety rules

1. **Never guess a version endpoint.** A wrong probe creates phantom updates.
   Ask the user to help with packet capture.

2. **Never assume bundle IDs.** Verify from installed app or cask metadata.

3. **Stop on ambiguity.** The user has tools (Charles, mitmproxy, `defaults read`)
   that you don't. Asking is faster than guessing.

4. **Cross-reference with existing code.** Before declaring "not integrated",
   search thoroughly — the bundle ID might be covered by a broader source.

5. **Respect the architecture.** Same bundle ID + undetectable channel = blocked.
   Don't propose workarounds that bypass the cross-channel safety gate.

6. **Document what you can't do.** A "blocked, reason: ..." entry is more
   valuable than silence. Future readers need to know what was investigated.

7. **A feed is not the app.** Bundle id, name, and version in a vendor feed / cask /
   product-details JSON may all differ from the real installed bundle. For any
   multi-channel app, a channel recipe stays **needs-verify** (not ✓) until
   `application-test/channel-verify` runs green against a real bundle of that
   channel. Don't let "the JSON says so" stand in for a mounted bundle.

8. **Write it for the public repo.** See the section below. The audit is published;
   the machine it was produced on is not.

## § Writing for a public repo

An audit is produced by poking at one machine and is then published. Those two
facts pull in opposite directions, and the whole job is keeping the findings while
dropping the machine.

The rule that governs it: **`docs/` was gitignored because software fingerprint is
a personal profile** — a list of which apps someone runs, at which versions, on
which channels, sketches their work environment. `app-audits/` is the exception,
so each file has to carry the exception's cost.

### Never write

- Absolute paths containing the account name (`/Users/<name>/…`). Use `~/…`.
  `/Applications/Foo.app` is fine — it names no one.
- Emails, account names, licence keys, order or receipt numbers, tokens, cookies,
  session ids, serial numbers, or any UUID/device id read off the machine.
- IPs, hostnames, LAN topology, Wi-Fi names, VPN or tailnet names, node names.
- Enterprise software that identifies an employer (corp VPN clients, corp IM,
  internal ad-hoc builds by name).
- The owner's purchase/subscription state ("我买了 Pro", "试用还剩 N 天").

### The class that actually slips through

The list above is easy and audits are usually already clean of it. What slips
through is subtler — three shapes that all *look* like legitimate forensic
evidence:

**1. Which channel this machine runs the app on.**

```
✗ KDDefaults.plist `IncludeBetaBuilds=true` → 本机在 **beta**
✓ KDDefaults.plist `IncludeBetaBuilds=true` 时判定为 **beta**
```

Same key, same value, same verdict — the second one just doesn't say whose machine
it is. Nothing of engineering value is lost: what a reader needs is the preference
key and which value selects which channel.

**2. The narrative of toggling a preference to test the other channel.**

```
✗ **stable 也已本机验证**（临时翻 `sparkleIncludePrereleases`→`--scan`→还原）
✓ **stable 也已在真实 bundle 上验证**（`sparkleIncludePrereleases=false` 时
   `--scan` 结果=stable；验证用的临时改动已还原）
```

State the method and that it was reverted, not a first-person account of an
afternoon on someone's laptop.

**3. Incidental facts about the machine's environment.** The Raycast audit
explained a TLS handshake failure by saying this machine runs an interception
proxy. The finding is worth keeping; the machine is not:

```
✗ SSLV3_ALERT_HANDSHAKE_FAILURE 系本机 MITM 代理拦截所致
✓ 经中间人代理探测该端点时会看到 SSLV3_ALERT_HANDSHAKE_FAILURE，
   那是端点拒绝被拦截，与 auth 无关；直连即 200
```

### Keep

Observed version numbers, observation dates, HTTP status codes, captured response
bodies, vendor endpoints, regexes, vendor Team IDs, and the audited app's own
bundle id. These are the evidence the document exists for. Only strip the framing
that points at the owner — the numbers and facts stay.

Mentioning another app to compare mechanisms ("跟 Chrome 一样走 Keystone") is
ordinary engineering prose and stays. Cross-listing what else is installed
("本机还装了 X、Y、Z") is the inventory and goes.

### Two judgement calls to raise with the user, not decide alone

- **The file's existence is itself a signal** when the app is NOT in any recipe
  registry. For an app the registry already names, an audit adds nothing — the repo
  already says we support it. For one it doesn't, publishing the audit says someone
  ran that app. Ask before adding the first audit for an unsupported app.
- **`docs/app-audits/README.md` is the highest-risk file in the tree**, because it
  aggregates every app's state into one place — that is the profile in miniature.
  Keep its lines to app name, link, coverage and date. No per-app channel state, no
  "temporarily flipped X" notes.

## File map

Verification harness:
- `application-test/` — `channel-verify` runs production detect()+probe against a
  real `.app`/`.dmg`. Its evidence goes in the audit doc, not in `records/`
  (untracked; `check_app_audits.py` rejects links to it).

Core (read as needed):
- `DuoUpdaterCore/Sources/DuoUpdaterCore/Models/ReleaseChannel.swift` — channel enum + detect()
- `DuoUpdaterCore/Sources/DuoUpdaterCore/Sources/ChannelBinding.swift` — per-app preference resolvers
- `DuoUpdaterCore/Sources/DuoUpdaterCore/Recipes/<family>.swift` — one app family's probes, GitHub rules, changelog recipes and channel proofs (`AppRecipeIndex.swift` lists the families)
- `DuoUpdaterCore/Sources/DuoUpdaterCore/Sources/VendorProbeRecipe.swift` — probe struct + `VendorProbeRegistry` (derived)
- `DuoUpdaterCore/Sources/DuoUpdaterCore/Sources/GitHubReleasesSource.swift` — GitHub rule struct + `GitHubReleaseRegistry` (derived)
- `DuoUpdaterCore/Sources/DuoUpdaterCore/Sources/ChangelogRecipe.swift` — changelog recipe struct + `ChangelogRecipeRegistry` (derived)
- `DuoUpdaterCore/Sources/DuoUpdaterCore/Sources/SparkleAppcastSource.swift` — Sparkle channel filtering
- `DuoUpdaterCore/Sources/DuoUpdaterCore/Engine/SourceStack.swift` — source priority order (the one place it is decided)
- `DuoUpdaterCore/Sources/DuoUpdaterCore/Engine/UpdateChecker.swift` — runs that order; first answer wins
- `CHANNEL_COVERAGE_TODO.md` — channel gap analysis
- `docs/app-audits/` — persisted audit results

Fetching (see the fragile-recipe skill):
- Validate regexes against raw bytes saved to a file, not WebFetch's markdown
- Always use a browser-like User-Agent
