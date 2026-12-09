import Testing
import Foundation
@testable import DuoUpdaterCore

/// Regressions found reviewing the structured-decoding batch. Each one is pinned
/// with the *real* bytes that exposed it, because every defect here was invisible
/// to the tests that shipped with the change: those asserted the shapes the new
/// code already handled. A fixture written from the implementation cannot catch
/// the implementation being wrong about the feed.

// MARK: - HBuilderX: Markdown inline code must not reach the user as backticks

/// Verbatim from `https://hx.dcloud.net.cn/zh-cn/Tutorial/changelog/ReleaseNote_release.md`
/// (fetched 2026-08-22). Four of the nine backticked items in the live top-10
/// window, plus a plain item and the trailing-link shapes, so this exercises the
/// interaction between link-consumption and code-span unwrapping rather than
/// either alone.
private let hbuilderXCodeSpanFixture = #"""
## 5.24.2026081301
* 新增 云打包 通过`CLI pack cancel`取消打包 [文档](https://hx.dcloud.net.cn/cli/pack) <https://issues.dcloud.net.cn/pages/issues/detail?id=30500>
* 新增 云打包 通过`CLI pack`支持广告等更多参数 [文档](https://hx.dcloud.net.cn/cli/pack) <https://issues.dcloud.net.cn/pages/issues/detail?id=30645>
* 修复 部分情况下编辑器卡顿的Bug [详情](https://issues.dcloud.net.cn/x)
* 新增 云打包 通过`CLI pack status`查询打包记录 [文档](https://hx.dcloud.net.cn/cli/pack?id=pack-query)

## 5.23.2026072902
* 新增 云打包 通过`CLI logcat pack`获取打包控制台日志 [文档](https://hx.dcloud.net.cn/cli/logcat-pack)
"""#

@Test func hbuilderXUnwrapsInlineCodeInsteadOfShowingBackticks() throws {
    let recipe = try #require(
        ChangelogRecipeRegistry.recipe(forBundleID: "io.dcloud.HBuilderX"),
        "HBuilderX stable recipe must exist")
    let changelog = try #require(
        ChangelogExtractor.extract(from: hbuilderXCodeSpanFixture, using: recipe))

    let allItems = changelog.entries.flatMap(\.items)
    #expect(!allItems.isEmpty)
    // The whole point: the HTML source this replaced spelled these `<code>…</code>`
    // and `stripTags` removed the wrapper, so the migration must not start showing
    // the Markdown equivalent as punctuation.
    for item in allItems {
        #expect(!item.contains("`"), "backtick leaked into rendered note: \(item)")
    }
    // …while keeping the code TEXT, which is the part that carries the meaning.
    #expect(allItems.contains("新增 云打包 通过CLI pack cancel取消打包"))
    #expect(allItems.contains("新增 云打包 通过CLI logcat pack获取打包控制台日志"))
    // A plain item is untouched, and the trailing links are still consumed.
    #expect(allItems.contains("修复 部分情况下编辑器卡顿的Bug"))
}

@Test func markdownUnwrapLeavesUnpairedAndDoubleBackticksAlone() {
    // A span that never closes is not a span — leave the user's literal character.
    #expect(ChangelogExtractor.unwrapMarkdownInlineCode("cost is 50`") == "cost is 50`")
    // Double-backtick spans exist so the code text can itself contain a backtick.
    #expect(ChangelogExtractor.unwrapMarkdownInlineCode("run ``a `b` c`` now") == "run a `b` c now")
    // A span may cross one line break (CommonMark reads it as a space), but not
    // a blank line, which ends the paragraph.
    #expect(ChangelogExtractor.unwrapMarkdownInlineCode("a`b\nc`d") == "ab\ncd")
    #expect(ChangelogExtractor.unwrapMarkdownInlineCode("a`b\n\nc`d") == "a`b\n\nc`d")
}

/// The flag is opt-in: a recipe reading HTML must keep a literal backtick a
/// vendor typed. Pinning this from the registry rather than a hand-written list
/// so a future recipe that sets `markdownSource` shows up here.
///
/// "Really is Markdown" is checked by where the body comes from, not by what it
/// looks like, and there are exactly two such places: a Markdown file (`.md` / `.mdx`), and a GitHub
/// release `body`, which is Markdown by the API's own definition. The second was
/// added for Headlamp, whose notes are Markdown TABLES that
/// `GitHubMarkdownParser` refuses (see `HeadlampChangelogRecipeTests`), so its
/// recipe reads the same JSON with regexes — and inherits the same backticks and
/// `[text](url)` links the `.md` recipes have to unwrap. Kept as two named shapes
/// rather than widened to "any JSON": a vendor's own JSON API is not Markdown,
/// and unwrapping there would eat punctuation the vendor typed.
///
/// A templated recipe's body comes from `sourceTemplate`, so that is the address
/// checked for it (Kimi Code's `binaries/{version}/changelog.en.md`).
///
/// A third named shape: Moshi's release manifests
/// (`cdn.getmoshi.app/<track>/latest/manifest.json`), whose `notes` field is the
/// same Markdown the app's own What's New renders — each opens with a
/// `## What's Changed` heading and spells options as inline code (`` `-L` ``).
/// Tower's public histories embed raw Markdown headings, code spans and links
/// as the text of HTML list items.
@Test func onlyMarkdownSourceRecipesUnwrapCodeSpans() {
    func bodyIsMarkdown(_ recipe: ChangelogRecipe) -> Bool {
        if let template = recipe.sourceTemplate { return template.hasSuffix(".md") || template.hasSuffix(".mdx") }
        let source = recipe.source
        if source.path.hasSuffix(".md") || source.path.hasSuffix(".mdx") { return true }
        if source.host == "cdn.getmoshi.app" && source.path.hasSuffix("/latest/manifest.json") { return true }
        if source.host == "www.smartgit.dev", source.path == "/changelogs/changelog-26.2.txt" {
            return true
        }
        if source.host == "www.git-tower.com",
           ["/updates/tower3-mac/stable/releases", "/updates/tower3-mac/beta/releases"].contains(source.path) {
            return true
        }
        return source.host == "api.github.com" && source.path.hasSuffix("/releases")
    }
    let flagged = ChangelogRecipeRegistry.recipes.filter(\.markdownSource)
    #expect(flagged.allSatisfy(bodyIsMarkdown),
            "markdownSource belongs on recipes whose body really is Markdown")
    #expect(!flagged.isEmpty, "HBuilderX stable + alpha should be flagged")
}

// MARK: - Postman: items keep the whitespace normalization the regex path had

/// Verbatim slice of `https://mkt.cdn.postman.com/www-next/release-notes/app-release-notes.json`
/// (fetched 2026-08-22) — the 12.19.0 note whose line carries a trailing space,
/// which is the exact byte the migration dropped on the floor.
@Test func postmanItemsAreWhitespaceNormalizedLikeTheRegexPathWas() {
    let items = StructuredChangelogDecoder.postmanItems(
        from: "Improved the experience of working with collections, environments, and API specifications. \r\n"
            + "Fixed  an  issue  where  the  sidebar  flickered.\r\n")
    #expect(items == [
        "Improved the experience of working with collections, environments, and API specifications.",
        "Fixed an issue where the sidebar flickered.",
    ])
}

/// The length floor must measure the *normalized* line, as `minItemLength` did
/// after `clean`. Otherwise a line of nothing but spaces clears a `>= 10` check
/// and renders as an empty bullet.
@Test func postmanLengthFloorMeasuresTheTrimmedLine() {
    #expect(StructuredChangelogDecoder.postmanItems(from: "             \r\nreal content here\r\n")
            == ["real content here"])
}

// MARK: - SunLogin: one malformed element must not take the whole feed down

/// Shape check, not a live-feed claim: today's payload is well formed. The point
/// is the *contract* — the file's own header promises "an entry with no usable
/// notes yields fewer entries", and a non-optional field turned that into all-or
/// -nothing, dropping the user back to the embedded web page.
@Test func sunLoginSkipsAMalformedEntryInsteadOfLosingTheFeed() throws {
    let body = #"""
    {"logs":[
      {"logs":"<ol><li>15.6.1</li><li>Fixed a crash on launch</li></ol>","updatedate":"2026-08-01 10:00:00"},
      {"logs":null,"updatedate":"2026-07-01 10:00:00"},
      {"logs":"<ol><li>15.6.0</li><li>Added remote print</li></ol>","updatedate":"2026-06-01 10:00:00"}
    ]}
    """#
    let changelog = try #require(StructuredChangelogDecoder.decodeSunLogin(body, maxEntries: 40))
    #expect(changelog.entries.map(\.version) == ["15.6.1", "15.6.0"])
    #expect(changelog.entries.first?.date == "2026-08-01")
}

/// A junk `updatedate` must not become a junk subtitle — the retired regex
/// required a `\d{4}-\d{2}-\d{2}` shape and dropped anything else.
@Test func sunLoginRejectsAMalformedDateRatherThanShowingIt() throws {
    let body = #"""
    {"logs":[{"logs":"<ol><li>15.6.1</li><li>Fixed a crash</li></ol>","updatedate":"soon"}]}
    """#
    let changelog = try #require(StructuredChangelogDecoder.decodeSunLogin(body, maxEntries: 40))
    #expect(changelog.entries.first?.date == nil)
}

/// Inner markup inside an `<li>` gets the same cleaning the retired recipe's
/// defaults (`stripTags: true, decodeEntities: true`) applied.
@Test func sunLoginCleansMarkupInsideAnItem() throws {
    let body = #"""
    {"logs":[{"logs":"<ol><li>15.6.1</li><li>Fixed <b>copy</b> &amp; paste in the <a href='#'>viewer</a></li></ol>","updatedate":"2026-08-01 10:00:00"}]}
    """#
    let changelog = try #require(StructuredChangelogDecoder.decodeSunLogin(body, maxEntries: 40))
    #expect(changelog.entries.first?.items == ["Fixed copy & paste in the viewer"])
}

// MARK: - Zed: a release with no bullets still gets an entry

/// `v1.5.3-pre`'s real body, verbatim (1 of the newest 100 releases on
/// 2026-08-22). `GitHubMarkdownParser` returns nil for it — no bullets — and the
/// retired zed.dev recipe had a `<p>` item pattern that covered exactly this, so
/// skipping it meant a Preview user on that build saw no entry for their own
/// installed version.
@Test func zedKeepsAReleaseWhoseNotesAreProseNotBullets() throws {
    let body = #"""
    {"tag_name":"v1.5.3-pre","prerelease":true,"published_at":"2026-05-14T12:00:00Z",
     "body":"No public-facing changes in this release. [View the commits](https://github.com/zed-industries/zed/compare/v1.5.2-pre...v1.5.3-pre)"}
    """#
    let feed = "[\(body)]"
    let changelog = try #require(StructuredChangelogDecoder.decodeZedGitHubReleases(feed, channel: .preview, maxEntries: 15))
    let entry = try #require(changelog.entries.first)
    #expect(entry.version == "1.5.3")
    // The Markdown link is KEPT rather than flattened: the entry carries
    // `.markdown` item syntax, so it renders as a link the reader can follow.
    // (The Zed-only fallback this replaced flattened it to bare text, which was
    // the wrong call for a `.markdown` entry.)
    #expect(entry.items == [
        "No public-facing changes in this release. "
            + "[View the commits](https://github.com/zed-industries/zed/compare/v1.5.2-pre...v1.5.3-pre)",
    ])
}

/// …but a body with nothing renderable at all is still skipped, rather than
/// producing a bare version heading with an empty bullet under it.
///
/// The fallback that makes the test above pass now lives in `GitHubMarkdownParser`
/// rather than in a Zed-only branch here — every GitHub-sourced app has the same
/// shape and deserves the same treatment. Asserted through the public parser so
/// this stays true wherever the implementation sits.
@Test func aReleaseWithNothingRenderableIsStillSkipped() {
    #expect(GitHubMarkdownParser.parse(
        body: "## Heading only\n\n### Another\n", version: "1.0", date: nil) == nil)
    #expect(GitHubMarkdownParser.parse(
        body: "   \n\n  \n", version: "1.0", date: nil) == nil)
}

// MARK: - ChatWise: CRLF must not fold a whole entry into one line

/// Swift treats "\r\n" as ONE Character that is not equal to "\n", so
/// `split(separator: "\n")` does not split a CRLF body at all. ChatWise's feed is
/// LF today; this pins the behavior so the day it isn't, the bug is a red test
/// rather than a changelog that silently renders as a single giant bullet.
@Test func bulletItemsSplitCRLFBodies() {
    #expect(StructuredChangelogDecoder.bulletItems(from: "- first item\r\n- second item\r\n")
            == ["first item", "second item"])
    #expect(StructuredChangelogDecoder.bulletItems(from: "- first item\n- second item\n")
            == ["first item", "second item"])
}

// MARK: - The structural invariant nothing was asserting

/// `structuredFormat` silently disables `indexLinkPattern` in `ChangelogService`
/// (a structured recipe makes one request, not two), and a recipe carrying both a
/// `structuredFormat` and an `entryPattern` would run only one of them. Neither
/// combination fails at compile time, and neither fails loudly at runtime — it
/// just quietly produces the wrong thing. Derived from the registry so a new
/// recipe cannot slip past.
@Test func noRecipeMixesTheStructuredAndRegexPaths() {
    for recipe in ChangelogRecipeRegistry.recipes where recipe.structuredFormat != nil {
        #expect(recipe.entryPattern.isEmpty,
                "\(recipe.bundleID): structuredFormat and entryPattern are mutually exclusive")
        #expect(recipe.indexLinkPattern == nil,
                "\(recipe.bundleID): structuredFormat skips the two-stage fetch, so indexLinkPattern is dead")
    }
}

/// `feedPagePattern` replaces the page, so every other way of choosing the page
/// is dead beside it: `pageURL` never reads `sourceTemplate`, the two-stage fetch
/// would treat the feed-resolved page as an index, a structured decoder was
/// written for a different document, and the page is fetched with GET. None of
/// those fails at compile time. The pattern must also be anchored at both ends and
/// require `https`: `acceptedFeedPage` matches the whole string anyway, but an
/// unanchored pattern in the registry reads as a looser guard than it is.
@Test func feedPagePatternExcludesTheOtherSourceModes() {
    let recipes = ChangelogRecipeRegistry.recipes.filter { $0.feedPagePattern != nil }
    #expect(!recipes.isEmpty, "no feedPagePattern recipe left — this check would pass vacuously")
    for recipe in recipes {
        let pattern = recipe.feedPagePattern ?? ""
        #expect(recipe.sourceTemplate == nil, "\(recipe.bundleID): sourceTemplate is dead beside feedPagePattern")
        #expect(recipe.indexLinkPattern == nil, "\(recipe.bundleID): indexLinkPattern is dead beside feedPagePattern")
        #expect(recipe.structuredFormat == nil, "\(recipe.bundleID): feedPagePattern is regex-path only")
        #expect(recipe.httpMethod == .get, "\(recipe.bundleID): a feed-resolved page is fetched with GET")
        #expect((try? NSRegularExpression(pattern: pattern)) != nil, "\(recipe.bundleID): pattern does not compile")
        #expect(pattern.hasPrefix("^https://") && pattern.hasSuffix("$"),
                "\(recipe.bundleID): feedPagePattern must be anchored and https-only")
    }
}

/// `skipSections` is read only where the notes go through `GitHubMarkdownParser` —
/// the GitHub release formats. On any other recipe it is not an error, it is
/// *nothing*: the field is set, the headings stay, and the only symptom is
/// boilerplate the author thought they had removed. Derived from the registry so a
/// recipe cannot declare it against a format that will never look.
@Test func skipSectionsOnlyLandsOnAFormatThatReadsIt() {
    let formatsThatRead: Set<ChangelogRecipe.StructuredFormat> = [
        .gitHubReleases, .zedGitHubReleases, .maestroReleases, .flyEnvReleases,
    ]
    for recipe in ChangelogRecipeRegistry.recipes where !recipe.skipSections.isEmpty {
        let format = recipe.structuredFormat
        #expect(format.map(formatsThatRead.contains) == true,
                "\(recipe.bundleID): skipSections is a no-op on \(format.map(\.rawValue) ?? "the regex path")")
    }
}

/// `tagPattern` is read by the formats that use the shared GitHub decoder. Same failure shape as
/// `skipSections` above and the same reason for deriving it from the registry: on
/// any other format the field is not an error, it is *nothing* — the author has
/// declared which releases are this app's and every release is still taken.
///
/// The bite is worse than `skipSections`' cosmetic one, which is why this is a
/// separate check rather than a line folded into that one: the field exists to
/// keep a MONOREPO's other products out of the panel, so a no-op here renders
/// another product's changelog under this app's name.
@Test func tagPatternOnlyLandsOnAFormatThatReadsIt() {
    for recipe in ChangelogRecipeRegistry.recipes {
        guard let tagPattern = recipe.tagPattern else { continue }
        let format = recipe.structuredFormat.map(\.rawValue) ?? "the regex path"
        // `.maestroReleases` is `.gitHubReleases` over rewritten bodies.
        let formats: [ChangelogRecipe.StructuredFormat] = [.gitHubReleases, .maestroReleases, .flyEnvReleases]
        #expect(recipe.structuredFormat.map(formats.contains) == true,
                "\(recipe.bundleID): tagPattern is a no-op on \(format)")
        // A pattern that cannot compile is silently "no release is this app's",
        // which renders an empty panel rather than the wrong one — quieter than
        // the no-op above and just as wrong.
        #expect((try? NSRegularExpression(pattern: tagPattern)) != nil,
                "\(recipe.bundleID): tagPattern does not compile: \(tagPattern)")
        // Anchoring is the author's job (`taggedVersion` does not add it), and an
        // unanchored pattern silently widens: `desktop-v(…)` without `^` also
        // accepts a hypothetical `preview-desktop-v1.2.3`.
        #expect(tagPattern.hasPrefix("^") && tagPattern.hasSuffix("$"),
                "\(recipe.bundleID): tagPattern must be anchored both ends: \(tagPattern)")
    }
}

/// `headingPattern` is read only by `ChangelogExtractor` — the regex path. A
/// `.gitHubReleases`/`.zedGitHubReleases` recipe never reaches
/// `ChangelogExtractor` at all (it goes through `StructuredChangelogDecoder` →
/// `GitHubMarkdownParser`, which decides which headings to style on its own —
/// see `Changelog.parserGeneration`'s generation-3 entry), so setting
/// `headingPattern` there is not an error, it is *nothing*: the field is set and
/// nothing ever reads it. Same failure shape as `skipSections`/`tagPattern`
/// above, mirrored the other way — those two are no-ops on the regex path,
/// this one is a no-op on the structured path.
@Test func headingPatternOnlyLandsOnAFormatThatReadsIt() {
    for recipe in ChangelogRecipeRegistry.recipes where recipe.headingPattern != nil {
        #expect(recipe.structuredFormat == nil,
                "\(recipe.bundleID): headingPattern is a no-op on \(recipe.structuredFormat!.rawValue)")
    }
}

// MARK: - Waku

/// Waku's registered recipe reads GitHub releases, which carry the same bullets
/// AND the history the per-version `.md` files can't enumerate (the site root
/// 404s, so there is no index to walk).
@Test func wakuReadsGitHubReleases() throws {
    let recipe = try #require(ChangelogRecipeRegistry.recipe(forBundleID: "sh.waku"))
    #expect(recipe.structuredFormat == .gitHubReleases)
    #expect(recipe.source.host == "api.github.com")
}

/// The generic GitHub-releases decoder: stable only, newest first, `v` stripped,
/// and a prose-only release still gets an entry rather than a gap in the rail.
@Test func gitHubReleasesDecoderSkipsPrereleasesAndKeepsProseOnes() throws {
    let feed = #"""
    [{"tag_name":"v0.1.12","prerelease":false,"draft":false,"published_at":"2026-08-21T00:00:00Z",
      "body":"- Stream live output from Claude background tasks\n- Fix model selection for Cursor"},
     {"tag_name":"v0.2.0-rc1","prerelease":true,"draft":false,"published_at":"2026-08-21T00:00:00Z",
      "body":"- Something on a track the user did not choose"},
     {"tag_name":"v0.1.9","prerelease":false,"draft":false,"published_at":"2026-08-18T00:00:00Z",
      "body":"See CHANGELOG.md for details."}]
    """#
    let log = try #require(StructuredChangelogDecoder.decodeGitHubReleases(feed, maxEntries: 20))
    #expect(log.entries.map(\.version) == ["0.1.12", "0.1.9"])
    #expect(log.entries.first?.date == "2026-08-21")
    #expect(log.entries.last?.items == ["See CHANGELOG.md for details."])
}

@Test func swiftVMChangelogReadsOnlyAppReleasesOnEachTrack() throws {
    let feed = #"""
    [
      {"tag_name":"v1.14.0","prerelease":false,"draft":false,"published_at":"2026-11-22T18:42:38Z",
       "body":"## What's Changed\n* Show host CPU and memory usage for each VM\n* Scroll Windows guests at the trackpad's speed"},
      {"tag_name":"v1.14.0-beta.99","prerelease":true,"draft":false,"published_at":"2026-11-22T11:22:14Z",
       "body":"## What's Changed\n* Show host CPU and memory usage for each VM\n* Scroll Windows guests at the trackpad's speed"},
      {"tag_name":"qemu-builds","prerelease":true,"draft":false,"published_at":"2026-10-23T11:50:46Z",
       "body":"QEMU as scripts/build-qemu.sh builds it, for the release workflows to put into the app."},
      {"tag_name":"v1.13.0","prerelease":false,"draft":false,"published_at":"2026-11-09T21:13:03Z",
       "body":"## What's Changed\n* Run accelerated guests at the Mac's refresh rate, up to 120 Hz"},
      {"tag_name":"v1.13.0-beta.94","prerelease":true,"draft":false,"published_at":"2026-11-09T20:57:43Z",
       "body":"## What's Changed\n* Run accelerated guests at the Mac's refresh rate, up to 120 Hz"},
      {"tag_name":"v1.0.0","prerelease":false,"draft":false,"published_at":"2026-10-11T16:48:47Z","body":null},
      {"tag_name":"beta-channel","prerelease":true,"draft":false,"published_at":"2026-10-11T15:05:52Z",
       "body":"Rolling Sparkle appcast for the beta channel. Do not delete."}
    ]
    """#
    let stableRecipe = try #require(ChangelogRecipeRegistry.recipe(
        forBundleID: SwiftVMChannel.bundleID, channel: .stable))
    let betaRecipe = try #require(ChangelogRecipeRegistry.recipe(
        forBundleID: SwiftVMChannel.bundleID, channel: .beta))
    let stable = try #require(ChangelogService.parse(stableRecipe, body: feed))
    let beta = try #require(ChangelogService.parse(betaRecipe, body: feed))

    #expect(stable.entries.map(\.version) == ["1.14.0", "1.13.0"])
    #expect(beta.entries.map(\.version) == ["1.14.0-beta.99", "1.13.0-beta.94"])
    #expect(stable.entries.first?.date == "2026-11-22")
    #expect(beta.entries.first?.date == "2026-11-22")
    #expect(stable.entries.first?.items == [
        "Show host CPU and memory usage for each VM",
        "Scroll Windows guests at the trackpad's speed",
    ])
    #expect(beta.entries.first?.items == stable.entries.first?.items)
}

// MARK: - Three apps moved off the web view (verbatim slices, fetched 2026-08-22)

/// Alcove's changelog API: majors holding point releases. Flattened per MINOR,
/// because the minor is what the row shows; the major's `description` describes a
/// release line and is deliberately dropped.
@Test func alcoveFlattensMinorsAndLabelsFeaturesAndFixes() throws {
    let body = #"""
    {"updated":"June 2026","entries":[
      {"version":"1.7","description":"Duo mode, a pill shape for notchless displays.",
       "minors":[
         {"version":"1.7.9","date":"30 Jun 2026",
          "note":"Banner suppression will come back soon, needs a rework.",
          "features":["Added extended support for AirPlay"],
          "fixes":["Removed banner suppression (temporarily)","Optimized focus on startup"]},
         {"version":"1.7.8","date":"28 Jun 2026","note":null,
          "features":["Added AutoMix support"],"fixes":[]}]}]}
    """#
    let log = try #require(StructuredChangelogDecoder.decodeAlcoveChangelog(body, maxEntries: 30))
    #expect(log.entries.map(\.version) == ["1.7.9", "1.7.8"])
    #expect(log.entries[0].date == "30 Jun 2026")
    #expect(log.entries[0].items == [
        "Banner suppression will come back soon, needs a rework.",
        "Features", "Added extended support for AirPlay",
        "Fixes", "Removed banner suppression (temporarily)", "Optimized focus on startup",
    ])
    // An empty group contributes no heading, and the major's description never appears.
    #expect(log.entries[1].items == ["Features", "Added AutoMix support"])
    #expect(!log.entries.contains { $0.items.contains { $0.contains("pill shape") } })
}

/// Docker's release notes in Markdown. The seven platform installer links each
/// release opens with are the same URLs every time and say nothing about what
/// changed — they must not become items. Everything after them must.
@Test func dockerDropsTheInstallerLinksAndFlattensInlineOnes() throws {
    let recipe = try #require(ChangelogRecipeRegistry.recipe(forBundleID: "com.docker.docker"))
    let body = """
    ## 4.87.0

    <em class="text-gray-400 italic">2026-08-17</em>


    Download Docker Desktop:
    - [Windows](https://desktop.docker.com/win/main/amd64/236836/Docker%20Desktop%20Installer.exe)
    - [Mac (Apple chip)](https://desktop.docker.com/mac/main/arm64/236836/Docker.dmg)
    - [Linux (Debian)](https://desktop.docker.com/linux/main/amd64/236836/docker-desktop-amd64.deb)

    ### Updates

    - [Docker Compose v5.4.0](https://github.com/docker/compose/releases/tag/v5.4.0)
    - Linux kernel `v7.0.12`

    ### Bug fixes and enhancements

    #### For all platforms

    - Fixed a bug where the in-app update failed with identical paths.

    ## 4.86.0

    <em class="text-gray-400 italic">2026-08-10</em>

    ### Updates

    - Docker Engine v29.7.2
    """
    let log = try #require(ChangelogExtractor.extract(from: body, using: recipe))
    #expect(log.entries.map(\.version) == ["4.87.0", "4.86.0"])
    #expect(log.entries[0].date == "2026-08-17")
    #expect(log.entries[0].items == [
        "Docker Compose v5.4.0",          // link flattened, not `[…](…)`
        "Linux kernel v7.0.12",           // backticks unwrapped
        "Fixed a bug where the in-app update failed with identical paths.",
    ])
    #expect(!log.entries[0].items.contains { $0.contains("desktop.docker.com") })
}

/// Kiro's feed carries three products. The installed app is the IDE, so a CLI or
/// Web note must never appear under an IDE version heading.
@Test func kiroKeepsOnlyIDEEntriesAndNormalizesTheDate() throws {
    let recipe = try #require(ChangelogRecipeRegistry.recipe(forBundleID: "dev.kiro.desktop"))
    let body = """
    <rss><channel>
    <item>
      <title>CLI: Spec Review Mouse Support and Automatic Stream Recovery</title>
      <link>https://kiro.dev/changelog/cli/2-19</link>
      <guid>https://kiro.dev/changelog/cli/2-19</guid>
      <pubDate>Wed, 19 Aug 2026 21:00:00 GMT</pubDate>
      <category>CLI</category>
      <description><![CDATA[This release brings mouse support to the spec review screen.]]></description>
    </item>
    <item>
      <title>IDE 1.0.337: Agent Focus, Permissions, Custom Agents, and More</title>
      <link>https://kiro.dev/changelog/ide/1-0-337</link>
      <guid>https://kiro.dev/changelog/ide/1-0-337</guid>
      <pubDate>Tue, 18 Aug 2026 00:00:00 GMT</pubDate>
      <category>IDE</category>
      <description><![CDATA[Permission Improvements and Configured Windows Shells.]]></description>
    </item>
    <item>
      <title>IDE: Nested AGENTS.md and Long-Session Efficiency</title>
      <link>https://kiro.dev/changelog/ide/nested</link>
      <guid>https://kiro.dev/changelog/ide/nested</guid>
      <pubDate>Thu, 13 Aug 2026 00:00:00 GMT</pubDate>
      <category>IDE</category>
      <description><![CDATA[Agents can now read a nested AGENTS.md next to the files they touch.]]></description>
    </item>
    </channel></rss>
    """
    let log = try #require(ChangelogExtractor.extract(from: body, using: recipe))
    #expect(log.entries.count == 2, "the CLI entry must not appear")
    #expect(log.entries[0].version == "1.0.337")
    #expect(log.entries[0].title == "Agent Focus, Permissions, Custom Agents, and More")
    // RFC-822 narrowed: no weekday, no time, no zone.
    #expect(log.entries[0].date == "18 Aug 2026")
    // An unversioned IDE entry is kept — it has a title, and dropping it would
    // silently lose more than half of the live feed's IDE entries.
    #expect(log.entries[1].version.isEmpty)
    #expect(log.entries[1].title == "Nested AGENTS.md and Long-Session Efficiency")
}

@Test func keyCastrChangelogUsesOfficialStableVersionTags() throws {
    let recipe = try #require(ChangelogRecipeRegistry.recipe(forBundleID: "io.github.keycastr", channel: .stable))
    let feed = #"""
    [
      {"tag_name":"v0.11.1","draft":false,"prerelease":false,"published_at":"2026-09-07T02:02:43Z",
       "body":"* Adjust Minimal visualizer keystroke filtering options by @colinta in https://github.com/keycastr/keycastr/pull/354\r\n"},
      {"tag_name":"v0.10.5","draft":false,"prerelease":false,"published_at":"2025-11-24T03:50:37Z",
       "body":"Includes a fix for #314 , where a change in input source could be delayed."}
    ]
    """#
    let notes = try #require(ChangelogService.parse(recipe, body: feed))
    #expect(notes.entries.map(\.version) == ["0.11.1", "0.10.5"])
    #expect(notes.entries.first?.date == "2026-09-07")
    #expect(notes.entries.first?.items == ["Adjust Minimal visualizer keystroke filtering options"])
}
