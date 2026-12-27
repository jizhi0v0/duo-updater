import Foundation

/// A normalized, render-ready changelog: the *output* of running a
/// `ChangelogRecipe` against a vendor's changelog page. The detail window renders
/// this natively (version headers + bulleted lists), so the app never has to
/// embed a vendor's own page styling — which is how we sidestep the "white text
/// on white background / content cut off" problems some pages show in a bare
/// `WKWebView`.
///
/// `Codable` on purpose: this is the shape an offline pipeline can pre-compute and
/// (later) ship in a remote catalog, and it's also what `ChangelogExtractor`,
/// `StructuredChangelogDecoder`, and `GitHubMarkdownParser` produce on-device —
/// the last of those directly for Homebrew formula release notes too, not only
/// for app changelogs. Either way the renderer only ever sees this struct.
public struct Changelog: Codable, Sendable, Hashable {

    /// The extraction logic's generation. TWO cross-launch disk caches stamp every
    /// entry they write with this number and treat a stored entry whose number
    /// doesn't match the running build's as a miss — falls through to the network,
    /// exactly like a cold cache: `ChangelogDiskCache` (app changelogs) and
    /// `BrewFormulaReleaseService`'s own on-disk cache (Homebrew formula release
    /// notes, which are also parsed by `GitHubMarkdownParser` — same generation,
    /// same rule, separate store — see both types' doc comments). That's what lets
    /// a parser fix reach a version whose notes were already cached under the OLD
    /// logic: without this, an entry written by an older build is served forever
    /// for that exact version, no matter what extraction has learned since
    /// (issue #112).
    ///
    /// **Bump this whenever a change could alter what a PREVIOUSLY-parsed version's
    /// `Changelog` would come out as** — a change to parsing/extraction *rules*, not
    /// merely support for a newly-encountered vendor shape that no cached entry
    /// could have hit. That covers two different kinds of change, both of which
    /// need a bump:
    /// - the extraction CODE: `ChangelogExtractor`, `StructuredChangelogDecoder`,
    ///   `GitHubMarkdownParser`;
    /// - the per-recipe DATA in `ChangelogRecipeRegistry` (`Recipes/<family>.swift`)
    ///   that's threaded into that code and changes its output just as directly —
    ///   `entryPattern`, `itemPatterns`, `skipSections`, `stripTags`,
    ///   `escapedMarkup`, `markdownSource`, `minItemLength`, `newestLast`,
    ///   `maxEntries`, `source`, `headingPattern`, and so on. A recipe edit that
    ///   changes what an EXISTING cached version's notes would parse to (not just
    ///   what a *new* release's notes will) is exactly as invalidating as a code
    ///   change; two
    ///   already-merged commits prove it — `0d9d424` (Figma moved to a different
    ///   feed with a different `entryPattern`, same bundle id) and `a6ac16b`
    ///   (`skipSections` added, changing BetterDisplay's existing releases' output).
    ///
    /// Each of the four files above carries a pointer comment back here for exactly
    /// this reason: the constant living only in the cache file, which a parser
    /// author has no reason to ever open, is the same hand-maintained-list failure
    /// this codebase has already been bitten by (see
    /// `VendorProbeRecipe.channelAnchorSurface`'s doc comment). Unlike that surface,
    /// there is no mechanical derivation for "did extraction's output change" —
    /// parsing is a function from (recipe data, page bytes) to `Changelog`, not a
    /// field list reflection can enumerate — so the closest available mechanical
    /// guard is `ChangelogParserGenerationGuardTests`, which pins the actual parsed
    /// output of two registry-driven fixtures and fails when either moves.
    ///
    /// One line per bump — what changed and why:
    /// - 1: baseline. Introduced with the generation field itself (issue #112); no
    ///   prior bump history exists because the field didn't. Ships as of this
    ///   commit already carrying the `GitHubMarkdownParser.isImageOnly` HTML `<img>`
    ///   arm (`9963e3e`) and `ChangelogRecipe.skipSections` (`a6ac16b`), so those are
    ///   folded into generation 1 rather than triggering a bump on their own.
    /// - 2: Ollama's recipe gained a paragraph item pattern, so a release written as
    ///   prose (no bullet list) parses to an entry instead of being dropped. Notes
    ///   already cached for 0.34.0 were stored without 0.34.0's own entry.
    /// - 3: Keep a Changelog / GitHub category headings (`### Added`, `### Fixed`,
    ///   …) now survive as `.heading` blocks in `content` instead of being
    ///   silently flattened into `items` — `GitHubMarkdownParser` styles a heading
    ///   only when it has ≥2 non-boilerplate sibling headings AND contains no
    ///   digit (a version-restating heading like UTM's `Changes (v5.0.4)` or
    ///   Rockxy's `Rockxy 0.38.3 (build 58)` fails that second test and stays
    ///   folded away exactly as before); `ChangelogRecipe.headingPattern` lets a
    ///   hand-written recipe (Mac Performance Monitor) opt in unconditionally.
    ///   Notes already cached under the old logic had every group's heading
    ///   dropped with no way to tell which category a line belonged to.
    /// - 4: HTML entity decoding is one left-to-right pass instead of a loop over a
    ///   `Dictionary`, whose iteration order Swift randomises per process — so a
    ///   double-escaped note (`&amp;lt;`, a vendor showing the reader a literal
    ///   `&lt;`) decoded once on one launch and twice on the next, and whichever
    ///   reading the cache happened to catch is now wrong half the time. Typeless's
    ///   decoder also splits CRLF bodies correctly, so an entry cached from one kept
    ///   only its first note.
    /// - 5: Claude Desktop moved from a regex recipe to `.claudeDesktopChangelog`,
    ///   which keeps only General + Code and groups them under New / Improved / Fixed
    ///   headings the way the in-app "What's new" does. Notes already cached were one
    ///   unheaded list that also carried Cowork and "No user-facing changes." lines.
    /// - 6: Raycast's v1 recipe moved its `source` to `/changelog/macos-v1`. The old
    ///   path had turned into a copy of the v2 page, so notes already cached for a
    ///   1.104.x install are the 2.x train's.
    /// - 7: Blender's recipe follows the target version's minor page instead of a
    ///   fixed `/5.1/`, and parses LTS pages. Notes already cached for a 5.2.x
    ///   install are 5.1's.
    /// - 8: `GitHubMarkdownParser` reads changelogithub's release bodies: a
    ///   heading's leading `&nbsp;` indent is dropped, a bullet's
    ///   `&nbsp;-&nbsp; by @x in <url> [<samp>…</samp>](…)` attribution is cut at the
    ///   separator, and the changes nested under a bare `**scope**:` bullet become
    ///   items (`**scope**: change`) instead of the label alone. Notes already
    ///   cached from such a body kept the entities and tails and lost the nested
    ///   changes. The nested-scope rule is not changelogithub's alone: of 2,652
    ///   release bodies (the last 30 of each GitHub source, 2026-10-01) it also
    ///   changed AirCard v1.2.5 and cc-switch v3.10.1–v3.10.3, each label-only item
    ///   replaced by its nested changes.
    /// - 9: `GitHubMarkdownParser` stops at a line that is only a
    ///   `<!-- lang:xx -->` comment. magpie appends a full Chinese translation
    ///   below `<!-- lang:zh -->`, under the same English headings, so notes
    ///   already cached from its releases list every change twice.
    /// - 10: `GitHubMarkdownParser`'s strict pass keeps a bullet nested under a
    ///   top-level bullet, as an item of its own right after its parent, instead
    ///   of dropping it. HandBrake nests every library bump under
    ///   `- Updated libraries`, so notes already cached showed that line alone.
    ///   Of 3,710 release bodies (the last 30 of every GitHub rule's and CLI
    ///   tool's repo, every GitHub recipe's own page, HandBrake and Keka;
    ///   2026-10-08) it changed 41 sources, adding 1,511 lines and removing none.
    /// - 11: `GitHubMarkdownParser` drops a section headed
    ///   `Changes in version X` when X is older than the release being parsed.
    ///   Keka's hot-fix bodies repeat the previous release that way, so notes
    ///   already cached for 1.6.7 and 1.6.3 carry 9 and 14 items for one fix
    ///   each. The same 3,710 bodies changed nowhere else.
    /// - 12: `GitHubMarkdownParser` does not keep a nested bullet that is only an
    ///   emphasised thank-you (`*Thank you [x](…)!*`). Generation 10 made
    ///   KeepingYouAwake's per-translation credits into items; the same 3,710
    ///   bodies lose 64 such lines, all KeepingYouAwake's, and nothing else.
    /// - 13: the generation-11 cut also reads `vX Changes` (upscayl v2.9.8),
    ///   `Notes from vX` (freelens v1.6.1) and `Everything from X`
    ///   (vorssaint-utils v3.3.4/v3.3.5), still only for an X older than the
    ///   release. Notes already cached for those carry the earlier release's
    ///   notes too: 19, 21, 85 and 89 items for 5, 1, 2 and 6 of their own.
    /// - 14: OpenCode desktop's recipe reads the releases API the way the OpenCode
    ///   CLI does (`.opencodeReleases`) instead of scraping the releases page's
    ///   `<li>`s. Notes already cached carry each release's
    ///   `@handle: <pull-request title>` contributor credits as changes.
    /// - 15: Audacity 3's recipe reads the releases API filtered to
    ///   `Audacity-3.*` tags instead of the first page of the releases HTML, and
    ///   the 4.0 alpha/beta id `org.audacityteam.Audacity` (the 3.x id in another
    ///   case) gets the stable 4.x notes from a recipe windowed to 4+. Notes
    ///   already cached for such a 4.0.0 build are Audacity 3's.
    /// - 16: Calibre's recipe keeps its "New features" / "Bug fixes" category
    ///   `<h3>`s as headings. Notes already cached for a release list both
    ///   categories as one unheaded run.
    /// - 17: `GitHubMarkdownParser` keeps the prose of a short prose-only block
    ///   under a notice heading (Migration, Upgrade notes, Breaking change, …)
    ///   in a body that has bullets. Notes already cached for Jan 0.8.5 lack its
    ///   Migration notes, among them that Intel Macs should stay on 0.8.4. It
    ///   also joins a list item's hard-wrapped lines onto it: notes already
    ///   cached from Audacity, darktable or Diri keep only each item's first line.
    /// - 18: Sublime Text's recipe keeps the "Build " in its entry versions
    ///   (`Build 4215`, the string the probe offers and the bundle reports).
    ///   Notes already cached for a build carry the bare `4215`.
    /// - 19: `GitHubMarkdownParser`'s prose pass drops a leading `•` from a line.
    ///   Notes already cached for a body typed as a `•` list (Junie 3659.4) keep
    ///   it, and the pane draws a second bullet beside it.
    /// - 20: a `markdownSource` recipe unwraps an inline code span that a hard
    ///   wrap splits across two lines. Notes already cached keep its backticks
    ///   (Mayoi 0.10.0's `` `mayoi <path>` ``), or pair them wrongly across
    ///   spans (Mac Performance Monitor's `MemoryInspection.parseBytes` note).
    ///   Of the 14 `markdownSource` recipes' live sources (2026-10-19), those two
    ///   items are the only ones that change.
    /// - 21: Cork follows the forum's release post instead of the retired blog
    ///   feed, and Inkscape accepts current MediaWiki headings. Cached Cork
    ///   notes for a 2.1.x target can otherwise keep showing 2.0.3 indefinitely.
    /// - 22: Longbridge Pro stable follows the official RSS, replacing cached
    ///   minor-version-page bodies with versioned summaries from the feed.
    /// - 23: WorkBuddy recognizes release lists after introductory paragraphs,
    ///   so cached notes that omit the newest release are fetched again.
    /// - 24: VMPal's macOS blog replaces the old list and publishes different
    ///   notes for already cached releases such as 0.36.
    /// - 25: Antigravity App and IDE keep the official section headings in
    ///   their release notes, including for previously cached versions.
    /// - 26: FlyEnv keeps the prose-only release documents that were missing
    ///   from the cached GitHub changelog.
    /// - 27: Aside 2.0 follows the official release articles, replacing 1.x
    ///   Markdown notes previously cached under 2.0 target versions.
    /// - 28: TaskPaper reads the new Hog Bay release list and Little Snitch 7
    ///   uses its own official notes instead of any cached 6.x entries.
    /// - 29: PPSSPP reads single-release articles from their detailed list.
    /// - 30: Diri strips the Odin tag prefix from cached release versions.
    /// - 31: Discard v2 notes cached for Raycast v1 after its archive redirected.
    /// - 32: Tagged GitHub notes use the image from their own release row.
    public static let parserGeneration = 32

    public let entries: [Entry]

    /// What the change lines in `items` are written in, so the renderer knows
    /// whether to parse them or print them.
    ///
    /// This is declared, never sniffed. A GitHub release body is Markdown and
    /// keeps its inline syntax through `GitHubMarkdownParser` (`**bold**`,
    /// `[text](url)`); everything scraped from a web page has already had its
    /// tags stripped by `ChangelogExtractor` and is plain prose. Rendering the
    /// first as plain text shows raw `**` and bracketed URLs to the user;
    /// rendering the second as Markdown would eat any stray `*` or `_` a vendor
    /// wrote literally. Neither is recoverable from the text itself.
    public enum ItemSyntax: String, Codable, Sendable, Hashable {
        case plain
        case markdown
    }

    /// Defaults to `.plain`: every producer except the GitHub one strips markup
    /// before it gets here, and a `Changelog` encoded before this field existed
    /// decodes without the key. NO LONGER the path that protects either on-disk
    /// changelog cache, though: `ChangelogDiskCache.Stored` and
    /// `BrewFormulaReleaseService`'s own `Stored` wrapper both carry a
    /// `parserGeneration` (see `Changelog.parserGeneration`) that fails to decode
    /// FIRST for an entry old enough to predate this field — by the time
    /// `parserGeneration` existed, `itemSyntax` already did, so nothing reaches this
    /// default through either cache any more. What still needs it: the "shape an
    /// offline pipeline can pre-compute and ship in a remote catalog" this type is
    /// also `Codable` for (see the type's own doc comment), which carries no
    /// generation wrapper at all — exercised directly (bypassing both caches) by
    /// `ChangelogItemSyntaxTests.syntaxSurvivesTheDiskCacheAndOldPayloadsDecode`.
    public let itemSyntax: ItemSyntax

    public init(entries: [Entry], itemSyntax: ItemSyntax = .plain) {
        self.entries = entries
        self.itemSyntax = itemSyntax
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        entries = try c.decode([Entry].self, forKey: .entries)
        itemSyntax = try c.decodeIfPresent(ItemSyntax.self, forKey: .itemSyntax) ?? .plain
    }

    /// Whether these notes say anything about `version` — i.e. whether the page
    /// they were parsed from knows that version exists yet.
    ///
    /// A vendor's update feed and their changelog page are published separately,
    /// and the feed routinely goes first. Fetched inside that window, a page is a
    /// perfectly good parse that has nothing to do with the version we fetched it
    /// for, and anything that files it *as* that version's notes is storing a
    /// wrong answer that reads as a right one. `ChangelogDiskCache` is where that
    /// matters most (see its doc comment for the two CleanShot X releases this
    /// cost) and `AppListModel`'s revalidation debt is the other.
    ///
    /// Permissive by construction: true unless the page can be *shown* to be
    /// behind. Entries that aren't version-shaped are not judged at all — Figma's
    /// feed is product announcements with no per-entry app version, so the post
    /// title fills `version` (`com-figma-Desktop.swift`), Cursor dates its entries
    /// (`version` reads `Sep 10, 2026`, with the prose in `title`), and the version
    /// an Xcode entry is filed under is `27.2 beta 1 (27B5019j)` while the page
    /// that key reads (`xcode-27_2-release-notes.json`) decodes to `Xcode 27.2
    /// Beta 3`, `… Beta 2`, `… Beta` (2026-10-16) — and neither is a page whose newest entry
    /// is at or ahead of `version`. Notion is NOT such a
    /// vendor, though its page recipe once was: the active `.notionPageChunk`
    /// recipe produces `7.34.0`-shaped versions, and it is one of the apps that
    /// does go provisional. A vendor who writes a version with fewer components
    /// than the build carries (`2.4` for `2.4.0.0`) still compares equal, since
    /// `VersionComparator` reads a missing trailing component as zero.
    ///
    /// What it does NOT distinguish is a page that publishes late from one that
    /// numbers its notes more coarsely than the builds it ships: Raycast's page
    /// says `2.4` where the build is `2.4.1.0`, and JetBrains Toolbox's says
    /// `3.8.1` where the build is `3.8.1.88030` (both read off this app's own
    /// cached entries against the version they are filed under, 2026-09-18) —
    /// neither vendor
    /// is behind, and both read as behind here. That is the intended direction to
    /// be wrong in, since the answer to "behind" is to read the page again rather
    /// than to discard it, but it is why this must not be surfaced to a user or
    /// used to page a maintainer as "the notes are stale".
    ///
    /// A `version` that isn't version-shaped is judged only when the page spells
    /// at least one entry the same way — same run of digits, letters and
    /// separators (`sameShape`) — and then by the whole string. AdGuard's beta
    /// feed and versions page both say `2.20 RC 1`, so a page that tops out at
    /// `2.20 RC 1` does not carry `2.20 RC 2`. Before, every page carried any
    /// version with a space in it, so the CleanShot failure — the previous
    /// release's notes filed under the new version for good — went unchecked
    /// there, and AdGuard's beta page dated `2.20 RC 1` two days after its feed
    /// did (feed `pubDate` 2026-10-06, page 2026-10-08). Sublime
    /// Text (`Build 4215`) and HyperFrames (`b272`) spell entries like their
    /// versions too. A page that spells them differently is still not judged:
    /// Xcode's above, and AdGuard's nightly page, whose entries are build numbers
    /// (`2.20.0.2625`) under a `2.20 Nightly 9` version — both would never match
    /// and would be re-read every `ChangelogDiskCache.provisionalWindow`.
    public func carries(version: String) -> Bool {
        guard let target = VersionComparator.comparableMarketingVersion(version) else {
            let wanted = Self.normalized(version)
            let spelledAlike = entries.map { Self.normalized($0.version) }
                .filter { Self.sameShape($0, wanted) }
            return spelledAlike.isEmpty || spelledAlike.contains(wanted)
        }
        // Judged against the newest version-shaped entry anywhere on the page
        // rather than the first one: a page carrying two trains (Raycast's v1 and
        // v2) is newest-first within a train, not across them, and being at or
        // ahead of `version` anywhere is enough to show the page is not simply
        // older than the version being filed under it. An entry that IS the
        // version needs no separate arm — it compares equal, so it cannot be
        // older than itself, whatever its spelling.
        let versions = entries.compactMap { VersionComparator.comparableMarketingVersion($0.version) }
        guard let newest = versions.max(by: { VersionComparator.isNewer($1, than: $0) })
        else { return true }
        return !VersionComparator.isNewer(target, than: newest)
    }

    /// Trimmed, lower-cased, inner whitespace collapsed to one space.
    private static func normalized(_ version: String) -> String {
        version.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// True when two normalized versions have the same sequence of digit runs,
    /// letter runs and separators: `2.20 rc 1` and `2.20 rc 2` do,
    /// `2.20 nightly 9` and `2.20.0.2625` do not.
    private static func sameShape(_ a: String, _ b: String) -> Bool {
        func shape(_ s: String) -> [String] {
            var out: [String] = []
            for c in s {
                let token = c.isNumber ? "0" : c.isLetter ? "a" : String(c)
                if (token == "0" || token == "a"), out.last == token { continue }
                out.append(token)
            }
            return out
        }
        return shape(a) == shape(b)
    }

    /// One released version's worth of notes.
    public struct Entry: Codable, Sendable, Hashable {
        /// Optional human-readable title for the release entry, when the vendor's
        /// changelog is organized around named posts rather than bare versions.
        /// Example: "Use Codex with Amazon Bedrock". Nil for version-centric feeds.
        public let title: String?
        /// The version string exactly as the page presents it, e.g. "4.8.8".
        public let version: String
        /// Human-readable release date as printed on the page (e.g.
        /// "23 March, 2026"); we keep it verbatim rather than parsing — it's for
        /// display only, and formats vary wildly across vendors. Nil when the page
        /// shows no date for this entry.
        public let date: String?
        /// The individual change lines, in document order. Emoji/category prefixes
        /// (✨ 🔔 🎨 …) are kept inline as the vendor wrote them. Always the full set
        /// of text lines, even when `content` also carries them interleaved with
        /// images or headings — so a text-only consumer never needs to walk
        /// `content`. A category heading (`### Added`) is NOT a change line and
        /// never appears here, styled or not — see `Block.heading` — except in an
        /// entry that carries `markdown`, where this is only the flat fallback
        /// reading of that body and keeps its headings as lines.
        public let items: [String]
        /// Notes, illustration images, and category headings in their original
        /// document order. Empty for the common (flat) case, where the renderer
        /// just bullets `items`. Populated when a recipe sets `imagePattern` AND
        /// the entry actually embeds an image (then the renderer walks this so a
        /// screenshot lands between the change lines exactly as it does on the
        /// vendor's page, WeChat) OR when at least one of the entry's headings
        /// earned a `.heading` block (see `Block.heading`) — either producer can
        /// populate this independent of the other, so an entry can carry headings
        /// with no images, images with no headings, or both.
        public let content: [Block]
        /// The notes as Markdown to render as written — the author's own headings,
        /// nested lists, code and emphasis — with the lines not worth showing
        /// already taken out (`AppcastMarkdownParser.renderableMarkdown`). Set only
        /// where the source IS Markdown (Sparkle's inline Markdown notes); nil
        /// everywhere else. When set, the Workbench renders this instead of
        /// `content`/`items`, which stay populated for text-only consumers.
        public let markdown: String?

        /// One ordered piece of a rich entry: a change line, an embedded image, or
        /// a category heading (`### Added`, `### Fixed`, …) worth styling as its
        /// own line rather than flattening into the notes around it. Never present
        /// in `items` — see that property's doc comment.
        public enum Block: Codable, Sendable, Hashable {
            case note(String)
            case image(URL)
            case heading(String)
        }

        public init(
            title: String? = nil, version: String, date: String?,
            items: [String], content: [Block] = [], markdown: String? = nil
        ) {
            self.title = title
            self.version = version
            self.date = date
            self.items = items
            self.content = content
            self.markdown = markdown
        }

        // Custom decode so an `Entry` encoded before `content` existed still
        // decodes — a missing key falls back to empty rather than throwing. As with
        // `itemSyntax` above, this is no longer what protects either on-disk
        // changelog cache (both wrap `Changelog` in a `Stored` type whose own
        // `parserGeneration` fails to decode first for an entry this old — see
        // `Changelog.parserGeneration`'s doc comment); it remains live for the
        // generation-less remote-catalog path this type is also `Codable` for.
        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            title = try c.decodeIfPresent(String.self, forKey: .title)
            version = try c.decode(String.self, forKey: .version)
            date = try c.decodeIfPresent(String.self, forKey: .date)
            items = try c.decode([String].self, forKey: .items)
            content = try c.decodeIfPresent([Block].self, forKey: .content) ?? []
            markdown = try c.decodeIfPresent(String.self, forKey: .markdown)
        }
    }
}

extension Changelog.Entry {
    /// Whether `title` is just this entry's version plus a build, "1.1 (25)": the
    /// title a Sparkle feed's entry gets when several builds share one version.
    /// The title already says the version, so a header shows it alone rather
    /// than with the version again beside it.
    public var titleNamesVersionAndBuild: Bool {
        guard let title, !version.isEmpty else { return false }
        return title.hasPrefix(version + " (") && title.hasSuffix(")")
    }
}
