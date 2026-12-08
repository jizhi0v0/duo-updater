# VendorProbeRecipe reference

Reads the latest version — and optionally the installer — straight from a vendor's
own endpoint, for apps no standard source (App Store / Sparkle / Homebrew / GitHub)
can resolve. `VendorProbeSource` runs these **last**, only after every standard
source misses, and swallows all failures to "unknown".

**This is the high-stakes path.** A wrong version makes the app lie — a phantom
"update available", or an installer aimed at the wrong build. The recipe's whole
design is about never doing that. The governing rule: *a probe that can't be made
confident must degrade to "unknown", never guess.*

## Order of preference for the endpoint

Pick the most robust source available; only fall down this list when forced:

1. **A version/JSON API** the vendor (or Homebrew's `livecheck`) already uses —
   stable, unambiguous, survives redesigns. Always prefer this.
2. **A redirecting "latest" download link** whose final filename carries the
   version (`…/Foo_3.2.1.dmg`) — robust, no body parsing. When a vendor site
   omits version segments or has no JSON API, always send a no-redirect
   HEAD/GET to its Apple Silicon / Universal download button to inspect
   `Location` before concluding no public version source exists.
3. **HTML scraping** of a product/release page — brittle; last resort. Comment it
   as such and expect to revisit it.

Tip: check the app's Homebrew cask `livecheck` block — it often names exactly the
stable endpoint you want.

## The recipe fields

> ⚠️ **The initializer is the reference; this page is a tour of the common half.**
> `VendorProbeRecipe.init` currently takes **29** parameters. Read it before you
> conclude a situation is unsupported — a recipe that "can't express this" is far
> more often a field nobody has read than a real limit.
> `DuoUpdaterCore/Sources/DuoUpdaterCore/Sources/VendorProbeRecipe.swift`

The ones you reach for first:

```swift
VendorProbeRecipe(
    bundleID: String,
    url: URL,                  // endpoint to probe
    mode: .responseBody,       // .redirectFilename | .responseBody | .zipEntryPlist | .redirectArchiveInfoPlist
    versionPattern: String,    // capture group 1 = version (anchored!)
    downloadURL: URL? = nil,   // where to send the user to download by hand
    changelogURL: URL? = nil,  // human-readable notes page (NOT the download)
    selectHighest: Bool = false,
    selectsHighestPublishedBuild: Bool = false,  // HEAD-walk to the newest build that EXISTS
    install: VendorInstallSpec? = nil,  // omit for detection-only (the safe default)
    followRedirects: Bool = true)
```

A `changelogURL` with no `ChangelogRecipe` for the same bundle id is flagged by
`duo verify` (`coverage:<bundle id>`, `noChangelogRecipe`): the pane would embed
the page rather than show structured notes. Either write the changelog recipe too,
or add the bundle id to `ChangelogCoverage.acknowledged`
(`CLI/Sources/DuoKit/ChangelogCoverage.swift`) with the reason there will not be one.

The rest, by the problem they solve — go to the source for the exact semantics:

| Problem | Field |
|---|---|
| Endpoint's version is `CFBundleVersion`, not the marketing string | `versionIsBuild`, `buildNamespace` |
| Compared value is an ugly build id; there is a human one to show | `displayVersionPattern` |
| Entry states its own release date | `publishedAtPattern` |
| Entry states the macOS window this release is for (moves release to release, so never pin it) | `minimumSystemVersionPattern`, `maximumSystemVersionPattern` |
| Multi-entry feed: version/URL/date must come from ONE entry | `entryStartPattern` |
| Endpoint serves a non-stable track | `channel` |
| One channel has more than one endpoint worth asking | `variant` |
| Build only runs on some Macs (arch / OS floor / exact macOS major) | `hostRequirement` (`minimumSystemVersion`, `exactSystemMajor`, `architectures`) |
| Endpoint only answers for a machine id already on disk | `identities` |
| One URL, several vendor-assigned rollout tracks | `track` |
| Service answers nothing to a GET (Omaha-style) | `requestBody` |
| WAF needs a Referer, or rejects the default UA | `requestHeaders` |
| Endpoint sometimes returns a "nothing new" / closed-track body | `transientBodyPattern`, `trackClosedPattern` |
| Recipe applies only to installed copies whose marketing version matches (a new major is a separate, often paid, product rather than the next version) | `installedVersionPattern` |
| Versions are commit hashes (no order of their own); the vendor publishes its release history | `buildLineage` — see `BuildLineage` |
| The endpoint names only the newest build of a track, by a commit (no order of its own), and the marketing version is frozen across builds | `headBuildPattern` + `buildNamespace: .vendor` — see `BuildLineage.head`; the installed side needs a scan that fills `vendorBuildVersion` (Blender: `BlenderBuildInfo`) |

- **`.redirectFilename`** — `url` is a stable link that 302s to the real package;
  HEAD it, follow redirects, parse the version out of the final filename. Preferred
  when a versioned download filename exists.
- **`.responseBody`** — GET `url`, apply `versionPattern` to the body. For APIs and
  appcasts.
- **`.zipEntryPlist(entry:key:)`** — `url` is a *small* zip (a stub installer); GET
  it, extract `entry`, read `key` from that plist. Downloads the whole archive, so
  never point it at a real installer.
- **`.redirectArchiveInfoPlist(entry:)`** — `.redirectFilename`, then read the app's
  `Info.plist` out of the resolved zip by HTTP `Range` (a few KB) and offer the
  bundle's own marketing version + build. For a vendor whose filename names a
  release the bundle doesn't report (iStat Menus: `…7.50.1.zip` holds a bundle
  saying 7.50, only the build moved). `versionPattern` then only has to recognise
  the file; don't combine it with `versionIsBuild` / `displayVersionPattern` /
  `buildLineage`.
- **`versionPattern`** — capture group 1 is the version (whole match if no group).
  **Anchor it** to the app's own field so it can't grab an unrelated number
  (a plugin version, a min-OS, a build of something else). JSON example:
  `#""version"\s*:\s*"([0-9]+\.[0-9]+\.[0-9]+)""#`.
- **`selectHighest`** — when the body lists many releases. Use ONLY for
  ascending-ordered feeds whose pattern matches *nothing but* app versions; with a
  body that also holds version-shaped noise, "first match" (the app's own field,
  listed first) is correct and "highest" would grab a bigger unrelated number.
- **`selectsHighestPublishedBuild`** — for a vendor that writes release notes for
  builds it never packaged (DeepSeek Harness's `-alpha.N` tags: notes yes, DMG 404).
  With `selectHighest` + a `.versionTemplate` install, the probe HEADs the highest
  candidate and walks down (bounded by `VendorProbeSource.publishedWalkLimit`) to
  the newest build that actually exists: `.ok` selects it, `.gone` walks past it,
  a `.transient` 5xx STOPS the walk (keeps the detected version, drops one-click,
  raises `installURLTransient`) so an outage is never reported as a deleted
  artifact. Costs one HEAD per check; a recipe that opts in must say why.
- **`followRedirects: false`** — for an endpoint that 302s to a *large binary*;
  reads the small 3xx body/`Location` instead of downloading the whole installer
  to read a version.

Extraction helpers on `VendorProbeRecipe` (pure, testable): `extractVersion`
(first match), `lastMatch` (last match — ascending feeds where newest is last),
`highestVersion` (max by version).

## The install spec (optional, highest-stakes)

Attach an `install` only when the app can be updated in place through its **own**
channel — never cross-channel. The download MUST be a notarized build signed by
the **same Team ID** as the installed copy; `VendorInstaller` enforces this gate,
but author defensively. If you can't verify that, ship **detection-only** (no
`install`) — the user downloads by hand.

`VendorInstallSpec(urlSource:, kind:, checksumPattern:, checksumFormat:, requestHeaders:, nestedArchivePath:)`
— `requestHeaders` for a download behind a WAF, `nestedArchivePath` when the app is
inside an inner archive:
- `kind`: `.zip` / `.dmg` / `.tarGz` / `.pkg` (drives unpacking; `.pkg` → opened in
  the system installer)
- `urlSource`: how to recover the installer URL from the body —
  `.bodyPattern` (first match), `.bodyPatternLast` (ascending feeds),
  `.bodyPatternRelative(_, base:)` (filename → resolve against base),
  `.bodyTemplate(_, fields:)` (build from several captures),
  `.redirect(URL)` (HEAD-follow a stable latest link), `.fixed(URL)`
- `checksumPattern`: optional regex (exactly one capture group) for a digest of
  the download in the same body, verified before unpacking — defense in depth on
  top of the signature gate. Use `{version}` (escaped as literal text by
  `VendorProbeSource`) when a manifest lists checksums for multiple versions so
  an older entry cannot match first. Byte-check a real download before wiring
  it: Signal's CDN staples after hashing, and Granola's and WorkBuddy's digests
  describe a different file than the one installed. Full procedure in
  [installer-safety.md](../../app-audit/references/installer-safety.md).
- `checksumFormat`: `.sha512Base64` (default, electron-builder's `sha512:`) or
  `.sha256Hex` (64 hex chars, either case); nothing else is supported
- **Exact signed package version (`requiresExactPackageVersion`):** when a
  rolling download URL, scraped download page, or lag-prone enclosure can serve
  an older signed official bundle under a newer advertised version, enable
  exact signed version verification in `VendorProbeSource` and test that an
  older signed bundle throws `packageVersionMismatch`.

### `kind` is a safety decision, not just an unpacking hint

Since the default install policy became `.alwaysOverwrite` (2026-08-14), a running
app gets its bundle replaced and is then restarted. The argument that this is safe
rests on one invariant:

> **An app that installs anything outside its own `.app` bundle — a daemon, a
> launch item, a system extension, a helper in `/Library` — must be `kind: .pkg`.**

`.pkg` goes to macOS's own installer, which places those siblings properly.
`.zip` / `.dmg` / `.tarGz` are unpacked and the bundle is swapped **and nothing
else** — so choosing one of those for an app with sibling components ships an
updated `.app` next to stale daemons, with no error and nothing to notice.

Nothing in the code enforces this; it is a property of the recipes as written.
When authoring:

- Mount/expand the artifact and look at what is actually in it. If the vendor
  ships a `.pkg`, run
  `.agents/skills/coverage-discovery/scripts/check-bundle.sh <pkg>` to check the
  installer signature, Gatekeeper verdict, non-app payload paths, and
  `preinstall`/`postinstall` scripts (never execute the package; scripts that
  mutate user TCC databases or unsafe global state keep the app detection-only).
- Look for a `LaunchDaemons` / `LaunchAgents` / `PrivilegedHelperTools` entry, a
  bundled system extension, or a `Contents/Library/LoginItems` the vendor also
  registers globally.
- If the vendor offers both a dmg and a pkg, prefer the **pkg** for anything that
  isn't a self-contained app.
- Existing examples: Tailscale (`kind: .pkg`, network extension + daemon), the
  Office suite and OneDrive (`.pkg`, MAU), Edge (`.pkg`). Chrome is `.dmg` and
  that is correct — Keystone lives inside the bundle.

If you cannot tell, ship **detection-only**. A missing one-click is a small loss;
a half-updated app with mismatched components is the kind of breakage that gets
blamed on the updater and is hard to diagnose.

## Validating against the real endpoint (do this before landing)

1. Note the **installed** version: `mdls -name kMDItemVersion "/Applications/<App>.app"`.
2. Fetch the endpoint to a file (see SKILL.md → Fetching) and run your
   `versionPattern` over the real body:

```bash
/usr/bin/python3 - <<'PY'
import re
body = open("/tmp/probe.html", encoding="utf-8").read()
m = re.search(r'<versionPattern here>', body)
print("extracted:", m.group(1) if m else None)
PY
```

3. **The extracted version must match or exceed the installed version.** If it's
   *lower*, your pattern caught the wrong number — fix it; do not ship. If you
   can't get a confident match, the right outcome is no recipe (app stays
   "unknown"), not a guess.

For an `install` spec, also confirm the resolved URL really points at the current
build and the host is the vendor's own.

## Register + test

Add the recipe to the `probes:` of the app's family file under
`DuoUpdaterCore/Sources/DuoUpdaterCore/Recipes/` (and the family to
`AppRecipeIndex.all` if it is new — `VendorProbeRegistry.recipes` is derived from
that index), with a comment naming where the version lives, the Team ID if it installs, and any
rollout/format gotcha (study the neighbors for their quirks, like Chrome's
fractional rollout or VLC's ascending appcast, not for their dated verification
logs). Measurements go to the family audit's `## 历史与实测`, not the comment; see
SKILL.md step 6.

Then regenerate the family's golden and commit it with the recipe (SKILL.md
step 7). The recording run fails on purpose; rerun without the variable:

```sh
DUO_RECORD_RECIPE_GOLDENS=1 swift test --package-path DuoUpdaterCore --filter RecipeGoldenTests
```

Add a fixture test that feeds a trimmed real body to the extraction helper and
asserts the version, e.g.:

```swift
#expect(VendorProbeRecipe.extractVersion(from: fixture, pattern: pattern) == "1.2.3")
```

Then `make test` — `swift test` alone skips the Python gates and the App-layer
target, which a recipe change routinely trips. Then hit the real endpoint with
`duo verify --only <bundle-id-fragment>` (run `make cli` first; `duo verify` uses
the *installed* CLI).

## Known-unfeasible (don't waste time)

Some endpoints can't be probed safely and are deliberately left out — account-gated
version APIs, JS bot-challenged appcasts, private SDK updaters, ad-hoc internal
builds. If the only path requires an auth token or defeating a bot wall, the honest
result is "unknown". See the comment block atop `VendorProbeRegistry` for the
current list and rationale.
