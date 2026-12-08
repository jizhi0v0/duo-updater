# ChangelogRecipe reference

Turns a vendor's changelog **page** into a structured `Changelog` that the detail
window renders natively (version headers + bulleted lists). This sidesteps the
problems of embedding a vendor page in a `WKWebView` — white-on-white text,
content cut off, site chrome. The pane picks the first of these that answers:

1. **structured extraction (this recipe)** — when a recipe exists for the bundle id
2. the update source's own structured log
3. `releaseNotesHTML` — raw inline notes the update source gave us (Sparkle, GitHub)
4. `changelogURL` embedded in a `WKWebView`
5. empty state

A recipe that fails to load drops the pane to the vendor page in a web view (or,
without one, to raw notes). That benign fallback is *why* you can author these
aggressively.

## The output model (what you're producing)

`Changelog { entries: [Entry] }`, `Entry { version: String; date: String?; items: [String] }`.
Date is kept **verbatim** as printed (display only — don't parse it). Items keep
their emoji/category prefixes (✨ 🔔 🎨) inline as the vendor wrote them.

## The recipe fields

> ⚠️ **The initializer is the reference; this page is a tour of the common half.**
> `ChangelogRecipe.init` currently takes **32** parameters. Beyond the ones below it
> also carries `channel`, `includesPromotedStable`, `ordersByPublishedDate`, `excludedChannels`, `sourceTemplate`,
> `versionFromTemplate`, `newestLast`,
> `imagePattern`, `headingPattern`, `minimumAppVersion`, `belowAppVersion`,
> `carriesOtherTrainEntries`,
> `structuredFormat`, `httpMethod`, `requestBody`, `acceptLanguage`, `skipSections`, `tagPattern`,
> `acknowledgedStaleEntry` and `feedPagePattern`. Read
> `DuoUpdaterCore/Sources/DuoUpdaterCore/Sources/ChangelogRecipe.swift` before
> concluding the registry can't express something.

```swift
ChangelogRecipe(
    bundleID: String,          // CFBundleIdentifier, lowercase by convention
    source: URL,               // the changelog page to fetch
    entryPattern: String,      // iterated; ONE MATCH = ONE VERSION BLOCK
    itemPatterns: [String],    // tried in order; first that yields ≥1 item wins
    mode: .html,               // .html | .json (default .html)
    stripTags: true,           // strip inner <b>/<a>… from captured text
    decodeEntities: true,      // &quot; &amp; &#39; … → real chars
    maxEntries: 40,            // changelogs run for years; cap the recent ones
    minItemLength: 1,          // drop change lines shorter than this after cleaning
    indexLinkPattern: nil)     // set for two-stage "index → latest" recipes (below)
```

`entryPattern` is matched with **dot-matches-newline + case-insensitive**, so a
single `.*?` spans a multi-line block. Named capture groups it consumes:
- `version` (**required**) — the version string
- `date` (optional) — wrap as `(?:…(?<date>…)…)?` so an entry with no date still matches
- `body` (optional) — the chunk `itemPatterns` then run against; if absent, the
  patterns run against the whole entry match

`itemPatterns` consume an `item` named group, else capture group 1, else the whole
match. **Redundancy is a feature**: list several patterns to survive a page's
old/new markup variants without branching code — the first that produces any item
wins per entry.

The recipe is `Codable`: a JSON-authored recipe needs only `bundleID` and
`source`; every other field takes the initializer's default when omitted. An
unknown key, or `null` for a non-optional field, fails to decode — the
convention for every recipe type is on `RecipeCoding`.

### `tagPattern` — for a MONOREPO's GitHub releases

Only `.gitHubReleases` reads it. Set it when the repo publishes several products
from one Releases list, which breaks that format's two silent assumptions: every
release is this app's, and the tag IS the version (minus a leading `v`).

`cline/cline` is the live case — dozens of `desktop-*` releases share the list with
the VS Code extension's `v*`, `cli-v*` and `sdk/sdk/v*`. Without a pattern the stable
rail rendered more foreign entries than real ones from the first 40 (**20 against
13** when measured on 2026-09-12), each a real release with real notes, so nothing
looked malformed; and every entry was titled `desktop-v0.0.26` rather than `0.0.26`.

Capture group 1 is the version; a group-less pattern is a pure filter and the tag
is read the usual way. **Anchor both ends** — matching is unanchored, and
`ChangelogReviewRegressionTests` now fails a pattern that isn't.

```swift
tagPattern: #"^desktop-v([0-9]+(?:\.[0-9]+){1,3})$"#
```

Rolling "latest feed" tags are releases in the list too (`desktop-beta` is
`prerelease: true` and carries a body), so the `$` anchor is what keeps a
permanently-present tag from rendering as an entry whose version never changes.

## Worked example — CleanShot X

Real markup (Nuxt, regular):

```html
<div class="version" data-v-62d3e76f>
  <div class="number" data-v-62d3e76f>4.8.8</div>
  <div class="date" data-v-62d3e76f>23 March, 2026</div>
  <ul class="changes" data-v-62d3e76f>
    <li class="change" data-v-62d3e76f>Fixed issue with recording microphone …</li>
    <li class="change" data-v-62d3e76f>Fixed bug with the &quot;Ask for Name&quot; dialog …</li>
  </ul>
</div>
```

Recipe:

```swift
ChangelogRecipe(
    bundleID: "pl.maketheweb.cleanshotx",
    source: URL(string: "https://cleanshot.com/changelog")!,
    entryPattern:
        #"<div class="version"[^>]*>\s*"#
        + #"<div class="number"[^>]*>(?<version>[^<]+)</div>\s*"#
        + #"(?:<div class="date"[^>]*>(?<date>[^<]*)</div>\s*)?"#
        + #"<ul[^>]*class="changes"[^>]*>(?<body>.*?)</ul>"#,
    itemPatterns: [#"<li[^>]*>(?<item>.*?)</li>"#]),
```

Note the loose attribute matching (`[^>]*`) so a stray `data-v-*` hash or
attribute-order change doesn't break the match.

## Two-stage recipes — `indexLinkPattern` (the per-version-page case)

Some vendors give **each release its own page** with no single "latest" or
all-versions page to parse (VLC's `/vlc/releases/3.0.23.html`, Ghostty's
`/docs/install/release-notes/1-3-1`). The naive recipe pins `source` to one
version's URL and needs a manual bump every release — workable but a chore.

If the vendor also publishes a **newest-first index** (a list of per-version
links, latest first), prefer a two-stage recipe instead:

- `source` points at the **index** page, not a changelog.
- `indexLinkPattern` is a regex whose `link` named group (else capture group 1)
  is the first per-version link. `ChangelogService` fetches `source`, takes the
  **first** match (= latest), resolves it against `source`, and runs
  `entryPattern`/`itemPatterns` on **that** detail page — which you write exactly
  as for a direct-source recipe.

This auto-tracks the latest release with zero maintenance, and — crucially —
**follows the real href**, so it sidesteps version→URL naming quirks. VLC folds
`3.0.19/3.0.20` (and `3.0.22/3.0.23`) onto a single page, so the page is *not*
always named after the latest version; templating a version number into the URL
would 404, but following the index link is always correct. It also needs **no
caller-supplied version**, so nothing changes in the app — the existing
`load(recipe)` path resolves the URL itself.

```swift
ChangelogRecipe(
    bundleID: "org.videolan.vlc",
    source: URL(string: "https://www.videolan.org/vlc/releases/")!,   // the index
    entryPattern: #"<h1[^>]*>(?:[\d.]+/)*(?<version>[\d.]+)\s*Fixes</h1>\s*(?<body>.*?)(?=<h1|</section>)"#,
    itemPatterns: [#"<li[^>]*>(?<item>.*?)</li>"#],
    maxEntries: 1,
    indexLinkPattern: #"href="(?<link>/vlc/releases/\d[^"]*\.html)""#)   // follow first link
```

Anchor `indexLinkPattern` tightly enough that nav/footer links (`/vlc/features.html`)
can't be picked — require the version-path shape (e.g. `/vlc/releases/\d…`). The
first match in document order must be the newest release; confirm that against
the real index (vendors put newest first, but verify).

When the vendor has no index but names each page after the version, template the
URL instead: `sourceTemplate` with `{version}`, `{majorMinor}` (one page per minor,
patches folded in: Blender), `{major}` (Opera) or `{appleDocVersion}` (Xcode). The
page then follows the installed or offered build, with nothing to bump. If the
per-version file never names its version (Kimi Code's `changelog.en.md` is just the
notes), set `versionFromTemplate` so the entry takes the version from the URL.

A version-pinned `source` is the last resort. It fails silently: it keeps parsing
the old page after the vendor ships, and nothing warns. Bumping it by hand is no
safer. Blender's recipe was pinned to `/5.1/`, and a plain bump to `/5.2/` parsed
zero entries: the LTS page words its heading differently and has no section the
old pattern ended on. If you must pin, run the pattern on the NEXT version's page
before calling the bump done.

## Feed-resolved pages — `feedPagePattern` (link-only Sparkle feeds)

When a Sparkle appcast inlines no notes and each item links its own page instead
(`<sparkle:releaseNotesLink>`, often once per `xml:lang`), the right page is the one
the update check already resolved: `RemoteVersion.changelogURL`, localized for this
reader by `SparkleAppcastParser.preferredVariant`. Don't template a `{lang}` into
`sourceTemplate`. That would be a second language decision, and it could disagree
with the parser's.

- `feedPagePattern` is an **anchored** (`^https://…$`) regex the resolved URL must
  match in full. A link anywhere else is not this recipe's page, so the recipe is
  not offered and the pane embeds that page as before. It is also not offered when
  the check has not answered.
- `source` is the **appcast**. Only `duo verify` reads it: with no update result,
  it resolves the newest item's link itself using the production parser.
- It can't be combined with `sourceTemplate`, `indexLinkPattern` or `structuredFormat`
  (`ChangelogReviewRegressionTests` enforces this).
- Each page is one version, so `maxEntries: 1`, and the disk cache is keyed on the
  page as well as the version. See Mac Mouse Fix's recipe and
  `MacMouseFixChangelogRecipeTests`.

Validate on **every** link both feeds publish, not just the head. All of them must
match the pattern, and each page's version must equal its item's
`sparkle:shortVersionString`.

## Validating against the real page (do this before landing)

Run the *same* regex over the fetched bytes and eyeball the result:

```bash
/usr/bin/python3 - <<'PY'
import re
h = open("/tmp/probe.html", encoding="utf-8").read()
entry = re.compile(
    r'<div class="version"[^>]*>\s*<div class="number"[^>]*>(?P<version>[^<]+)</div>\s*'
    r'(?:<div class="date"[^>]*>(?P<date>[^<]*)</div>\s*)?'
    r'<ul[^>]*class="changes"[^>]*>(?P<body>.*?)</ul>', re.S | re.I)
item = re.compile(r'<li[^>]*>(?P<item>.*?)</li>', re.S | re.I)
ms = list(entry.finditer(h))
print("entries:", len(ms))
for m in ms[:3]:
    items = item.findall(m.group("body"))
    print(f"  {m.group('version')} | {m.group('date')} | {len(items)} items | {items[0][:50]!r}")
PY
```

Healthy output for CleanShot: ~78 entries, sane version/date, ≥1 item each. If
entries == 0 your `entryPattern` is wrong; if items == 0 your `itemPatterns` are.

For a **two-stage** recipe, validate the whole chain end to end before landing:
fetch the index, apply `indexLinkPattern` to get the first link, fetch *that* URL,
then run the entry/item regexes on it. Confirm the followed URL is the latest
release and the detail parse yields sane entries — the same Python snippet, with a
`urljoin(index, first_link)` step in the middle.

## Register + test

Add the recipe to the `changelogs:` of the app's family file under
`DuoUpdaterCore/Sources/DuoUpdaterCore/Recipes/`, and the family to
`AppRecipeIndex.all` if it is new. `ChangelogRecipeRegistry.recipes` is derived
from that index.

The comment states the page's shape and why the patterns are anchored. Entry
counts, the newest version you saw and the date you checked go to the family
audit's `## 历史与实测` (SKILL.md step 6).

Then regenerate the family's golden and commit it with the recipe (SKILL.md
step 7). The recording run fails on purpose; rerun without the variable:

```sh
DUO_RECORD_RECIPE_GOLDENS=1 swift test --package-path DuoUpdaterCore --filter RecipeGoldenTests
```

Add a test to `ChangelogExtractorTests.swift` with an **inline fixture** (a trimmed
copy of the real markup, including at least one HTML entity to prove decoding) and
assert entry count, version, date, item count, and a decoded item. Include
edge-case assertions where applicable: single-digit day dates (`2026-12-5`),
localized endpoints requiring `acceptLanguage`, and series-pinned pages rejecting
entries from a different major/minor series. Pattern:

```swift
@Test func extractsXEntries() throws {
    let recipe = try #require(ChangelogRecipeRegistry.recipe(forBundleID: "<id>"))
    let cl = try #require(ChangelogExtractor.extract(from: fixture, using: recipe))
    #expect(cl.entries.first?.version == "…")
    #expect(cl.entries.first?.items.count == …)
}
```

For a two-stage recipe, also add a `ChangelogService.firstLink(in:pattern:base:)`
test (it's pure/offline): paste a trimmed index slice that includes a decoy
nav/footer link, and assert the resolved absolute URL is the latest release page —
proving the anchor skips non-version links. See `followsFirstVLCReleaseLink…`.

`swift test --filter ChangelogExtractorTests` is the tight loop while you iterate
on the regex. It is not the gate: finish on `make test`, which also runs the
Python checks and the App-layer target.

Then hit the real page — a fixture proves the regex against bytes you captured,
not against what the vendor serves today:

```sh
duo verify --only <bundle-id-fragment>
```

Run `make cli` first; `duo verify` uses the **installed** CLI and refuses one
built from a different tree. A changelog miss is cosmetic (the UI
falls back to embedding the vendor page), so this will not block you the way a
probe miss does — but a recipe that silently stopped matching looks exactly like
one that never ran.

## To see it in the UI (optional)

Run `make install` (stable signing identity, deployed to `/Applications`), then
open Changelog and select the app.
