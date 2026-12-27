import Foundation

/// Decodes the handful of vendor changelog feeds whose JSON is too irregular for
/// the regex `ChangelogExtractor` — nested objects, or entries that aren't in
/// newest-first document order. Pure and side-effect-free (no network) so each
/// format is unit-testable against a fixture string, exactly like
/// `ChangelogExtractor` and `VendorProbeRecipe.extractVersion`.
///
/// Totally defensive: malformed JSON, a missing channel, or an entry with no usable
/// notes yields fewer entries (or nil), never a throw — a nil/empty result is the
/// caller's signal to fall back to the embedded web page.
///
/// If you're changing what this file extracts (not just adding support for a new
/// vendor's structured format) — including a `ChangelogRecipe` field edit in the
/// registry (`Recipes/<family>.swift`, e.g. `skipSections`) that changes what an
/// EXISTING cached version parses to, not just new releases — bump
/// `Changelog.parserGeneration`; see its doc comment. A `Changelog` this produces
/// can be written to `ChangelogDiskCache` and served, unre-parsed, to a user on a
/// version their notes were already cached for; without the bump, this fix never
/// reaches them.
public enum StructuredChangelogDecoder {

    /// Dispatch on the recipe's structured format. nil when the body can't be parsed
    /// into at least one entry for the requested channel.
    /// - includesPromotedStable: for `.gitHubReleases` on a non-stable channel,
    ///   also keep the releases GitHub marks stable. See
    ///   `ChangelogRecipe.includesPromotedStable`.
    public static func decode(
        _ body: String, format: ChangelogRecipe.StructuredFormat,
        channel: ReleaseChannel?, maxEntries: Int?, skipSections: [String] = [],
        includesPromotedStable: Bool = false, tagPattern: String? = nil,
        ordersByPublishedDate: Bool = false
    ) -> Changelog? {
        switch format {
        case .warpChannelVersions:
            return decodeWarp(body, channel: channel ?? .stable, maxEntries: maxEntries)
        case .typelessReleaseNotes:
            return decodeTypeless(body, maxEntries: maxEntries)
        case .weChatDevToolsLog:
            return decodeWeChatDevTools(body)
        case .raycastAgents:
            return decodeRaycastAgents(body, maxEntries: maxEntries)
        case .chatwiseReleases:
            return decodeChatWise(body, maxEntries: maxEntries)
        case .orayVisitorRelease:
            struct Release: Decodable {
                let versionno: String
                let versiontype: String
                let memo: String
                let updatedate: String?
            }
            guard let release = try? JSONDecoder().decode(Release.self, from: Data(body.utf8)),
                  release.versiontype == (channel == .beta ? "develop" : "stable"), !release.versionno.isEmpty else { return nil }
            let items = release.memo.split(whereSeparator: \.isNewline)
                .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            guard !items.isEmpty else { return nil }
            return Changelog(entries: [.init(
                version: release.versionno, date: isoDay(release.updatedate), items: items)])
        case .sunLoginSoftwareLogs:
            return decodeSunLogin(body, maxEntries: maxEntries)
        case .gitHubDesktopChangelog:
            return decodeGitHubDesktop(body, maxEntries: maxEntries)
        case .postmanReleaseNotes:
            return decodePostman(body, maxEntries: maxEntries)
        case .jetBrainsProductReleases:
            return decodeJetBrainsProductReleases(body, maxEntries: maxEntries)
        case .zedGitHubReleases:
            return decodeZedGitHubReleases(
                body, channel: channel ?? .stable, maxEntries: maxEntries,
                skipSections: skipSections)
        case .gitHubReleases:
            return decodeGitHubReleases(
                body, channel: channel, maxEntries: maxEntries, skipSections: skipSections,
                includesPromotedStable: includesPromotedStable, tagPattern: tagPattern,
                ordersByPublishedDate: ordersByPublishedDate)
        case .flyEnvReleases:
            return decodeGitHubReleases(
                body, channel: channel, maxEntries: maxEntries, skipSections: skipSections,
                includesPromotedStable: includesPromotedStable, tagPattern: tagPattern,
                ordersByPublishedDate: ordersByPublishedDate,
                fallbackEntry: phpstudy_xpfme_com.proseReleaseNotes(body:version:date:))
        case .alcoveChangelog:
            return decodeAlcoveChangelog(body, maxEntries: maxEntries)
        case .notionPageChunk:
            return decodeNotionPageChunk(body, maxEntries: maxEntries)
        case .appleDeveloperReleaseNotes:
            return decodeAppleDeveloperReleaseNotes(body, maxEntries: maxEntries)
        case .superconductorChangelog:
            return decodeSuperconductor(body, maxEntries: maxEntries)
        case .claudeDesktopChangelog:
            return decodeClaudeDesktop(body, maxEntries: maxEntries)
        case .hyperFramesWhatsNew:
            return decodeHyperFramesWhatsNew(body)
        case .gotEmailReleases:
            return decodeGotEmailReleases(body, maxEntries: maxEntries)
        case .traeDocsChangelog:
            return decodeTraeDocsChangelog(body, maxEntries: maxEntries)
        case .longbridgeDesktopManifest:
            return decodeLongbridgeDesktopManifest(body)
        case .bageshuoChangelog:
            return com_bageshuo.decodeChangelog(body, maxEntries: maxEntries)
        case .maestroReleases:
            // Highest version first, then the cap: the RC track is offered the
            // highest version (`.highestVersion`), and the pane opens on entry 0.
            // List order puts an RC published before later stable patches below
            // them (1.1.0-RC under 1.0.2 and 1.0.1).
            guard let all = decodeGitHubReleases(
                body, channel: channel, maxEntries: nil, skipSections: skipSections,
                includesPromotedStable: includesPromotedStable, tagPattern: tagPattern,
                ordersByPublishedDate: ordersByPublishedDate,
                rewritingBody: MaestroReleaseNotes.normalized)
            else { return nil }
            let sorted = all.entries.enumerated().sorted { a, b in
                if VersionComparator.isNewer(a.element.version, than: b.element.version) { return true }
                if VersionComparator.isNewer(b.element.version, than: a.element.version) { return false }
                return a.offset < b.offset
            }.map(\.element)
            return Changelog(
                entries: maxEntries.map { Array(sorted.prefix($0)) } ?? sorted,
                itemSyntax: all.itemSyntax)
        case .iCollectionsRTF:
            return com_naarak_Collections.notes(from: body, maxEntries: maxEntries)
        case .opencodeReleases:
            guard let changelog = OpencodeRelease.parseNotes(Data(body.utf8)),
                  !changelog.entries.isEmpty
            else { return nil }
            guard let cap = maxEntries else { return changelog }
            return Changelog(entries: Array(changelog.entries.prefix(cap)), itemSyntax: changelog.itemSyntax)
        }
    }

    // MARK: - Warp (releases.warp.dev/channel_versions.json)

    /// Top-level shape we care about: `changelogs.<channel>.<versionKey> = {date,
    /// markdown_sections:[{title, markdown}]}`. Everything else in the document
    /// (current-version pointers, `oz_updates`, empty `sections`) is ignored.
    private struct WarpFeed: Decodable {
        let changelogs: [String: [String: WarpVersionNotes]]
    }
    private struct WarpVersionNotes: Decodable {
        let date: String?
        let markdownSections: [WarpSection]?
        enum CodingKeys: String, CodingKey {
            case date
            case markdownSections = "markdown_sections"
        }
    }
    private struct WarpSection: Decodable {
        let title: String?
        let markdown: String?
    }

    static func decodeWarp(
        _ body: String, channel: ReleaseChannel, maxEntries: Int?
    ) -> Changelog? {
        guard let data = body.data(using: .utf8),
              let feed = try? JSONDecoder().decode(WarpFeed.self, from: data),
              let versions = feed.changelogs[channel.rawValue]
        else { return nil }

        // The JSON is NOT in newest-first order. The version key is
        // `v0.YYYY.MM.DD.HH.MM.<channel>_NN`: the timestamp segment is fixed-width
        // zero-padded so it orders lexically, but the trailing `_NN` build counter is
        // variable-width — a plain lexical sort would rank `_9` above `_10`. So sort by
        // (timestamp string, build number) descending, comparing the counter
        // numerically.
        let orderedKeys = versions.keys.sorted {
            let a = sortKey($0), b = sortKey($1)
            return a.stamp != b.stamp ? a.stamp > b.stamp : a.build > b.build
        }

        var entries: [Changelog.Entry] = []
        for key in orderedKeys {
            guard let notes = versions[key] else { continue }
            let items = (notes.markdownSections ?? []).flatMap { bulletItems(from: $0.markdown) }
            guard !items.isEmpty else { continue }
            entries.append(.init(
                version: displayVersion(fromKey: key),
                date: displayDate(notes.date, key: key),
                items: items))
            if let cap = maxEntries, entries.count >= cap { break }
        }
        return entries.isEmpty ? nil : Changelog(entries: entries)
    }

    /// Newest-first sort key for a version key: the fixed-width timestamp prefix
    /// (compared lexically) and the trailing `_NN` build counter (compared as an Int,
    /// so a wider counter doesn't get mis-ranked by a leading digit). A key without
    /// the `.<channel>_NN` suffix sorts on its whole string with build 0.
    static func sortKey(_ key: String) -> (stamp: String, build: Int) {
        let stamp = key.replacingOccurrences(
            of: #"\.[a-z]+_\d+$"#, with: "", options: .regularExpression)
        var build = 0
        if let r = key.range(of: #"_\d+$"#, options: .regularExpression) {
            build = Int(key[r].dropFirst()) ?? 0
        }
        return (stamp, build)
    }

    /// `v0.2026.06.10.09.27.stable_01` → `0.2026.06.10.09.27.01` — drop the leading
    /// `v` and fold the trailing `.<channel>_NN` into a plain `.NN`, which is how
    /// the app itself spells its version and therefore what the vendor probe
    /// reports. The rail label has to line up with the version on the row next to
    /// it; a key with no `_NN` suffix keeps its bare timestamp.
    static func displayVersion(fromKey key: String) -> String {
        var v = key.hasPrefix("v") ? String(key.dropFirst()) : key
        v = v.replacingOccurrences(
            of: #"\.[a-z]+_(\d+)$"#, with: ".$1", options: .regularExpression)
        return v
    }

    /// `2026-06-10` for the rail subtitle. The JSON `date` is ISO-8601 whose offset
    /// form varies (`+0000` vs `+00:00`), so rather than parse it we just take the
    /// leading `YYYY-MM-DD` it always begins with. Falls back to reconstructing the
    /// date from the version key's `.YYYY.MM.DD.` components.
    static func displayDate(_ raw: String?, key: String) -> String? {
        if let raw, raw.count >= 10 {
            let ymd = String(raw.prefix(10))
            if ymd.range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) != nil {
                return ymd
            }
        }
        // `v0.2026.06.10.09.27.stable_01` → ["v0","2026","06","10",…]
        let parts = key.split(separator: ".")
        if parts.count >= 4,
           parts[1].count == 4, parts[2].count == 2, parts[3].count == 2 {
            return "\(parts[1])-\(parts[2])-\(parts[3])"
        }
        return nil
    }

    /// Turn one markdown section body ("* a\n* b ([#1](url))\n") into clean change
    /// lines: split on newlines, drop the leading `*`/`-`/`+` list marker, strip inline
    /// images and hard-break `<br>` tags, flatten `[text](url)` markdown links to just
    /// `text`, and trim. Blank lines vanish.
    static func bulletItems(from markdown: String?) -> [String] {
        guard let markdown else { return [] }
        return markdown
            // `whereSeparator`, not `separator: "\n"` — see the note in
            // `postmanItems`: Swift treats "\r\n" as one Character that does not
            // equal "\n", so a CRLF body would come back as a single giant line.
            // ChatWise's feed is LF today; this costs nothing and removes the
            // trap for the next vendor that isn't.
            .split(omittingEmptySubsequences: true, whereSeparator: { $0.isNewline })
            .map { line -> String in
                var s = line.trimmingCharacters(in: .whitespaces)
                s = s.replacingOccurrences(
                    of: #"^[*+-]\s+"#, with: "", options: .regularExpression)
                // Markdown allows raw HTML, and Typeless uses `<br>` for the hard break
                // after a lead-in phrase. We render plain strings, so it would show up
                // literally ("Dictate the way you think <br>"); the line split already
                // did the breaking, so just drop it.
                s = s.replacingOccurrences(
                    of: #"<br\s*/?>"#, with: " ",
                    options: [.regularExpression, .caseInsensitive])
                // Remove inline images outright, BEFORE link-flattening, so `![alt](url)`
                // doesn't decay to a stray `!alt`.
                s = s.replacingOccurrences(
                    of: #"!\[[^\]]*\]\([^)]*\)"#, with: "", options: .regularExpression)
                // Flatten `[text](url)` to `text`. The URL sub-pattern allows one level
                // of nested parens (e.g. a Wikipedia `..._(bar)` URL) so the match
                // consumes the whole link instead of leaving a dangling `)`.
                s = s.replacingOccurrences(
                    of: #"\[([^\]]*)\]\((?:[^()]|\([^()]*\))*\)"#, with: "$1",
                    options: .regularExpression)
                return s.trimmingCharacters(in: .whitespaces)
            }
            .filter { !$0.isEmpty }
    }

    // MARK: - WeChat DevTools (devtools.wxqcloud.qq.com.cn/…/logs/<channel>_v<ver>.json)

    /// One release's notes: `categories[]` of `{title, items[]}`, where each item is
    /// a line of Chinese prose prefixed by a literal ordinal and a backticked marker
    /// ("1. `F` 修复 …" / "1. `修复` …" — the marker vocabulary is inconsistent across
    /// channels, which is why it's stripped rather than mapped).
    ///
    /// The endpoint is per-version — the recipe templates `{version}` into the URL —
    /// so a document is always exactly ONE entry. There is no multi-version document
    /// to page through: the vendor's index (`history_<channel>.json`) carries only
    /// version→filename pointers, no notes.
    private struct WeChatDevToolsLog: Decodable {
        let version: String?
        let updateTime: String?
        let summary: String?
        let categories: [WeChatDevToolsCategory]?
        enum CodingKeys: String, CodingKey {
            case version
            case updateTime = "update_time"
            case summary = "desc"
            case categories
        }
    }
    private struct WeChatDevToolsCategory: Decodable {
        let title: String?
        let items: [String]?
    }

    static func decodeWeChatDevTools(_ body: String) -> Changelog? {
        guard let data = body.data(using: .utf8),
              let log = try? JSONDecoder().decode(WeChatDevToolsLog.self, from: data),
              let version = log.version?.trimmingCharacters(in: .whitespaces),
              !version.isEmpty
        else { return nil }

        var blocks: [Changelog.Entry.Block] = []
        var items: [String] = []
        for category in log.categories ?? [] {
            let lines = (category.items ?? []).compactMap { weChatDevToolsItem($0) }
            guard !lines.isEmpty else { continue }
            // The category title ("🐛 问题修复" / " 问题修复") is the only thing that
            // says what a group of lines IS, so it rides along as a heading note.
            if let title = category.title?.trimmingCharacters(in: .whitespaces), !title.isEmpty {
                blocks.append(.note(title))
                items.append(title)
            }
            for line in lines {
                blocks.append(.note(line))
                items.append(line)
            }
        }
        // Nightly builds can be published before Tencent has any categorized change
        // lines ready (`categories: []`). The same document still carries its channel
        // description in `desc`; keep that truthful vendor-authored context as the
        // release's fallback instead of treating a valid per-version document as a
        // broken recipe. Detailed categories continue to win whenever they exist.
        if blocks.isEmpty,
           let summary = log.summary.flatMap({ bulletItems(from: $0).first }) {
            blocks.append(.note(summary))
            items.append(summary)
        }
        guard !blocks.isEmpty else { return nil }
        return Changelog(entries: [.init(
            version: version,
            date: log.updateTime,
            items: items,
            content: blocks)])
    }

    /// Clean one change line: drop the literal ordinal every item carries ("1. " —
    /// the vendor authors these as markdown lists and every single one is numbered
    /// "1.", so they are decoration, not a sequence) and the leading backticked
    /// marker (`A` / `F` / `修复` / `新增`, inconsistent between channels and already
    /// implied by the category heading). Then run the shared markdown cleanup.
    /// nil when nothing readable is left.
    static func weChatDevToolsItem(_ raw: String) -> String? {
        var s = raw.trimmingCharacters(in: .whitespaces)
        s = s.replacingOccurrences(
            of: #"^\d+[.、)]\s*"#, with: "", options: .regularExpression)
        // Only a SHORT backticked token is a marker; a longer one is real inline
        // code the note is about (`wx.login`), which must survive.
        s = s.replacingOccurrences(
            of: #"^`[^`]{1,4}`\s*"#, with: "", options: .regularExpression)
        return bulletItems(from: s).first
    }

    private struct AgentsFeed: Decodable {
        struct Release: Decodable {
            let version: String?
            let created_at: String?
            let changelog: String?
        }
        let releases: [Release]
    }

    static func decodeRaycastAgents(_ body: String, maxEntries: Int?) -> Changelog? {
        guard let feed = try? JSONDecoder().decode(AgentsFeed.self, from: Data(body.utf8))
        else { return nil }
        var entries: [Changelog.Entry] = []
        for release in feed.releases {
            guard let version = release.version, !version.isEmpty else { continue }
            let items = bulletItems(from: release.changelog).map {
                $0.replacingOccurrences(of: #"^#{1,6}\s+"#, with: "", options: .regularExpression)
                    .replacingOccurrences(of: #"\*\*(.+?)\*\*"#, with: "$1", options: .regularExpression)
            }
            guard !items.isEmpty else { continue }
            entries.append(.init(version: version, date: isoDay(release.created_at), items: items))
            if let maxEntries, entries.count >= maxEntries { break }
        }
        return entries.isEmpty ? nil : Changelog(entries: entries)
    }

    // MARK: - ChatWise (releases.chatwise.app/releases)

    /// One published release. `changelog` is a markdown bullet list, `date` is
    /// ISO-8601. `assets` is the updater payload (per-platform archives + hashes)
    /// and is ignored here — the changelog pane only wants the notes.
    private struct ChatWiseRelease: Decodable {
        let version: String?
        let changelog: String?
        let date: String?
    }

    /// `2026-06-26T16:04:26.161Z` → `2026-06-26` for the rail subtitle; nil when
    /// the field is missing or isn't a leading `YYYY-MM-DD`.
    static func isoDay(_ raw: String?) -> String? {
        guard let raw, raw.count >= 10 else { return nil }
        let ymd = String(raw.prefix(10))
        guard ymd.range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) != nil
        else { return nil }
        return ymd
    }

    /// The document is a flat array in newest-first order (the same order the
    /// vendor's own /changelog page renders), so we keep it as-is and just cap.
    /// A release with an empty changelog is skipped rather than shown as a bare
    /// version heading, and does not count toward the cap.
    static func decodeChatWise(_ body: String, maxEntries: Int?) -> Changelog? {
        guard let data = body.data(using: .utf8),
              let releases = try? JSONDecoder().decode([ChatWiseRelease].self, from: data)
        else { return nil }

        var entries: [Changelog.Entry] = []
        for release in releases {
            guard let version = release.version?.trimmingCharacters(in: .whitespaces),
                  !version.isEmpty
            else { continue }
            let items = bulletItems(from: release.changelog)
            guard !items.isEmpty else { continue }
            entries.append(.init(
                version: version,
                date: isoDay(release.date),
                items: items))
            if let cap = maxEntries, entries.count >= cap { break }
        }
        return entries.isEmpty ? nil : Changelog(entries: entries)
    }

    // MARK: - super.engineering (releases.superconductor.so/changelog.json)

    private struct SuperconductorFeed: Decodable {
        let releases: [SuperconductorRelease]?
    }
    private struct SuperconductorRelease: Decodable {
        let version: String?
        let date: String?
        let groups: [SuperconductorGroup]?
    }
    private struct SuperconductorGroup: Decodable {
        let title: String?
        let commits: [SuperconductorCommit]?
    }
    /// `pr` is a number on most commits and `null` on some, and nothing here
    /// shows it, so it is not decoded at all.
    private struct SuperconductorCommit: Decodable {
        let message: String?
    }

    /// Newest-first, kept in document order. Each entry's heading is the first
    /// eight hex digits of its commit — what the installed bundle and the vendor
    /// probe both report — and each group's title leads its own commits. A group
    /// with no non-empty commit is dropped with its title (the vendor ships both: a
    /// `Features` group with `commits: []`, and a commit whose message is `""`), and
    /// a release left with nothing is skipped and does not count toward the cap.
    static func decodeSuperconductor(_ body: String, maxEntries: Int?) -> Changelog? {
        guard let data = body.data(using: .utf8),
              let feed = try? JSONDecoder().decode(SuperconductorFeed.self, from: data)
        else { return nil }

        var entries: [Changelog.Entry] = []
        for release in feed.releases ?? [] {
            guard let commit = release.version?
                    .trimmingCharacters(in: .whitespaces).lowercased(),
                  commit.count >= 8
            else { continue }
            var items: [String] = []
            for group in release.groups ?? [] {
                let lines = (group.commits ?? [])
                    .compactMap { $0.message?.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
                guard !lines.isEmpty else { continue }
                if let title = group.title?.trimmingCharacters(in: .whitespaces), !title.isEmpty {
                    items.append(title)
                }
                items.append(contentsOf: lines)
            }
            guard !items.isEmpty else { continue }
            entries.append(.init(
                version: String(commit.prefix(8)), date: isoDay(release.date), items: items))
            if let cap = maxEntries, entries.count >= cap { break }
        }
        return entries.isEmpty ? nil : Changelog(entries: entries)
    }

    // MARK: - Claude Desktop (claude.com/docs/cowork/changelog.md)

    /// The in-app "What's new" is what the user compares us against, so this
    /// reproduces its grouping rather than the docs page's. That modal reads an
    /// array baked into claude.ai's JS bundle where every note is
    /// `{surface, kind, text}`; read out of the bundle cached on this Mac
    /// 2026-09-13, it
    ///   - keeps only `general` + `code` in the Code tab (`general` + `cowork` in
    ///     the Cowork tab; `3p` never), and drops a release left with nothing;
    ///   - renders `kind` in the fixed order feat → improvement → fix, headed
    ///     "New" / "Improved" / "Fixed".
    /// We show the Code tab's view.
    ///
    /// The docs `.md` carries the same notes grouped by surface
    /// (`**General**` / `**Code**` / …) with no `kind`. `kind` is recovered from
    /// the note's first word: `Added` → New, `Fixed` → Fixed, anything else
    /// (`Changed`, `Improved`, `Updated`, `Removed`, …) → Improved. Checked
    /// against that bundle, every non-3P note in it (433 notes across 40 releases)
    /// comes out with its real `kind`; the only exception in the whole array is a
    /// 3P note starting `Published` filed as feat — 3P is dropped here anyway. This
    /// is an inference from the vendor's writing convention, not a field: a future
    /// "Introduced …" would land under Improved.
    ///
    /// Order within a group is the `.md`'s, which is not the modal's and has no
    /// single rule: of the 111 surface sections with two or more notes in the
    /// 2026-09-13 document, 49 are alphabetical, 20 more are by kind and then
    /// alphabetical, and the other 42 follow neither. So the same lines can appear in
    /// a different order than in-app. Only the surface order (General before Code)
    /// carries over.
    ///
    /// The `.md` has come in two shapes. Each release was an
    /// `<Update label="v<version>" description="<date>">` block; it is now (seen
    /// 2026-10-21) a line that is only `**v<version>**`, running to the next such
    /// line, with no date anywhere in the `.md` (the dates are only in the HTML
    /// page). Both are read, so a release in the bold shape has no date. In that
    /// shape an announcement ("Known issue: …", "Resolved: …") is a bold line
    /// inside the release above it, read like a surface that is not shown.
    ///
    /// Blocks whose label is not a `v<version>` (a "Known issue: …" announcement)
    /// are skipped, as are "No user-facing changes." placeholders. Items stay the
    /// text as written — plain, like the regex recipe this replaced.
    static func decodeClaudeDesktop(_ body: String, maxEntries: Int?) -> Changelog? {
        guard let blockRegex = try? NSRegularExpression(
            pattern: #"<Update label="v([^"]+)" description="([^"]*)">(.*?)</Update>"#,
            options: [.dotMatchesLineSeparators]),
              let boldRegex = try? NSRegularExpression(
            pattern: #"^[ \t]*\*\*v([0-9][^*\s]*)\*\*[ \t]*$"#,
            options: [.anchorsMatchLines])
        else { return nil }

        let ns = body as NSString
        let whole = NSRange(location: 0, length: ns.length)
        var blocks: [(version: String, date: String, text: String)] =
            blockRegex.matches(in: body, range: whole).map {
                (ns.substring(with: $0.range(at: 1)), ns.substring(with: $0.range(at: 2)),
                 ns.substring(with: $0.range(at: 3)))
            }
        if blocks.isEmpty {
            let starts = boldRegex.matches(in: body, range: whole)
            for (index, match) in starts.enumerated() {
                let from = match.range.location + match.range.length
                let to = index + 1 < starts.count ? starts[index + 1].range.location : ns.length
                blocks.append((ns.substring(with: match.range(at: 1)), "",
                               ns.substring(with: NSRange(location: from, length: to - from))))
            }
        }

        let shownSurfaces: Set<String> = ["general", "code"]
        let kinds = ["New", "Improved", "Fixed"]
        func kind(of note: String) -> String {
            let first = note.prefix { !$0.isWhitespace }
            return first == "Added" ? "New" : first == "Fixed" ? "Fixed" : "Improved"
        }

        var entries: [Changelog.Entry] = []
        for block in blocks {
            let version = block.version.trimmingCharacters(in: .whitespaces)
            guard !version.isEmpty else { continue }
            let date = block.date.trimmingCharacters(in: .whitespaces)

            var grouped: [String: [String]] = [:]
            var surface: String?
            for rawLine in block.text.split(whereSeparator: { $0.isNewline }) {
                let line = rawLine.trimmingCharacters(in: .whitespaces)
                if line.count > 4, line.hasPrefix("**"), line.hasSuffix("**") {
                    surface = line.dropFirst(2).dropLast(2).lowercased()
                    continue
                }
                guard let surface, shownSurfaces.contains(surface),
                      line.hasPrefix("* ")
                else { continue }
                let note = line.dropFirst(2).trimmingCharacters(in: .whitespaces)
                guard !note.isEmpty, note != "No user-facing changes." else { continue }
                grouped[kind(of: note), default: []].append(note)
            }

            var items: [String] = []
            var content: [Changelog.Entry.Block] = []
            for heading in kinds {
                guard let notes = grouped[heading], !notes.isEmpty else { continue }
                items.append(contentsOf: notes)
                content.append(.heading(heading))
                content.append(contentsOf: notes.map(Changelog.Entry.Block.note))
            }
            guard !items.isEmpty else { continue }
            entries.append(.init(
                version: version, date: date.isEmpty ? nil : date,
                items: items, content: content))
            if let cap = maxEntries, entries.count >= cap { break }
        }
        return entries.isEmpty ? nil : Changelog(entries: entries)
    }

    // MARK: - HyperFrames (static.heygen.ai/hyperframes-oss/desktop/whats-new-<build>.json)

    /// The app's own What's New dialog shows `summary`, then the `new`, `improved`
    /// and `fixed` lists under "New" / "Improved" / "Fixed" (`parseWhatsNew` in its
    /// `main/whatsNew.mjs`); this keeps that order. `title` and `scenes` are the
    /// dialog's illustrated header and are left out. Like the app, a file that is
    /// not schema 1 or names no `b<digits>` build is not read. b272 (Canary,
    /// 2026-10-06) has empty `new` and `improved`: only the headings with lines
    /// render.
    ///
    /// A `kind` of `hotfix` or `rollback` (hotfix files go back to b275) is a build the
    /// app lists by its title, `Fixes: <title>` for a hotfix, over its summary
    /// (the renderer's "Also since your last update" list); so for those the title
    /// line comes first. b347's lists and summary are all empty.
    private struct HyperFramesWhatsNew: Decodable {
        let schema: Int?
        let kind: String?
        let build: String?
        let date: String?
        let title: String?
        let summary: String?
        let new: [String]?
        let improved: [String]?
        let fixed: [String]?
    }

    static func decodeHyperFramesWhatsNew(_ body: String) -> Changelog? {
        guard let data = body.data(using: .utf8),
              let file = try? JSONDecoder().decode(HyperFramesWhatsNew.self, from: data),
              file.schema == 1,
              let build = file.build, build.range(of: #"^b[0-9]+$"#, options: .regularExpression) != nil
        else { return nil }

        func lines(_ raw: [String]?) -> [String] {
            (raw ?? []).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        }
        var items: [String] = []
        var content: [Changelog.Entry.Block] = []
        if file.kind == "hotfix" || file.kind == "rollback",
           let title = file.title?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty {
            let line = file.kind == "hotfix" ? "Fixes: \(title)" : title
            items.append(line)
            content.append(.note(line))
        }
        if let summary = file.summary?.trimmingCharacters(in: .whitespacesAndNewlines), !summary.isEmpty {
            items.append(summary)
            content.append(.note(summary))
        }
        for (heading, raw) in [("New", file.new), ("Improved", file.improved), ("Fixed", file.fixed)] {
            let notes = lines(raw)
            guard !notes.isEmpty else { continue }
            items.append(contentsOf: notes)
            content.append(.heading(heading))
            content.append(contentsOf: notes.map(Changelog.Entry.Block.note))
        }
        guard !items.isEmpty else { return nil }
        return Changelog(entries: [.init(
            version: build, date: isoDay(file.date), items: items, content: content)])
    }

    // MARK: - Longbridge Desktop Preview (…/longbridge-desktop/preview/latest.json)

    /// One document, one entry: the manifest's own `version` and `published_at`,
    /// and `release_notes.en` read as a JSON string so its escapes resolve. Each
    /// `- ` line is one change line; the `###` headings and the `**` around a
    /// bullet's label are dropped, so `- **Trade**: Added …` reads `Trade: Added …`
    /// as the stable page's `<li><strong>Trade</strong>: …` does. The manifest
    /// carries the newest build only, so its entry is that build whatever version
    /// the caller asked for.
    static func decodeLongbridgeDesktopManifest(_ body: String) -> Changelog? {
        guard let data = body.data(using: .utf8),
              let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let version = (root["version"] as? String)?
                  .trimmingCharacters(in: .whitespaces),
              !version.isEmpty,
              let notes = (root["release_notes"] as? [String: Any])?["en"] as? String
        else { return nil }

        let items: [String] = notes.components(separatedBy: .newlines).compactMap { line in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard trimmed.hasPrefix("- ") else { return nil }
            let text = String(trimmed.dropFirst(2))
                .replacingOccurrences(of: "**", with: "")
                .trimmingCharacters(in: .whitespaces)
            return text.isEmpty ? nil : text
        }
        guard !items.isEmpty else { return nil }
        return Changelog(entries: [.init(
            version: version, date: isoDay(root["published_at"] as? String), items: items)])
    }

    // MARK: - GotEmail (gotemail.shipcat.app/releases.json)

    /// The file is edited by hand, so this reads it the way the vendor's own
    /// What's New page does (`releasesHTML` in `/assets/site.js`, read 2026-10-09):
    /// anything in `releases` or `items` that is not an object is skipped, and a
    /// tag other than `new` / `changed` / `fixed` (any case) shows as Changed. The
    /// tag is kept as a lead-in rather than regrouped under headings: the page
    /// lists the lines in document order with a label on each, and so does the
    /// appcast's `<description>` (`<b>Changed:</b> …`).
    static func decodeGotEmailReleases(_ body: String, maxEntries: Int?) -> Changelog? {
        guard let data = body.data(using: .utf8),
              let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let releases = root["releases"] as? [Any]
        else { return nil }

        let labels = ["new": "New", "changed": "Changed", "fixed": "Fixed"]
        var entries: [Changelog.Entry] = []
        for case let release as [String: Any] in releases {
            guard let version = (release["version"] as? String)?
                    .trimmingCharacters(in: .whitespaces),
                  !version.isEmpty
            else { continue }
            var items: [String] = []
            for case let item as [String: Any] in release["items"] as? [Any] ?? [] {
                guard let text = (item["text"] as? String)?
                        .trimmingCharacters(in: .whitespacesAndNewlines),
                      !text.isEmpty
                else { continue }
                let tag = ((item["tag"] as? String) ?? "").lowercased()
                items.append("\(labels[tag] ?? "Changed"): \(text)")
            }
            guard !items.isEmpty else { continue }
            entries.append(.init(
                version: version, date: isoDay(release["date"] as? String), items: items))
            if let cap = maxEntries, entries.count >= cap { break }
        }
        return entries.isEmpty ? nil : Changelog(entries: entries)
    }

    // MARK: - TRAE (docs.trae.ai/ide/changelog)

    /// The page's text is a delta: an op `{"insert": "*", "attributes": {"lmkr":
    /// "1", …}}` opens each line and carries its kind (`heading: "h2"`, `list:
    /// "bullet1"` / `"bullet2"` / `"indent1"`), the ops after it are the line's text
    /// up to an `\n`. A mention (a link to another doc page) is an op whose insert
    /// is a single space; the words the page shows are `props.title` in its
    /// `dataMetaBlockProps` JSON. An image or a callout box is likewise one space,
    /// and drops out with the whitespace.
    ///
    /// An entry is an `h2` line, verbatim as its date, and the lines under it. The
    /// first plain (non-list) line that holds a version names the release; for a
    /// range ("v3.5.97 ~ 3.5.104", "v3.5.64 ～ 3.5.65", "v3.5.4 & 3.5.5") that is the
    /// LAST version in it, the build the range ends on and the one an install of
    /// it reports. Every other non-empty line is a note, a nested bullet as a line
    /// of its own after its parent. An entry with no version line is left out.
    static func decodeTraeDocsChangelog(_ body: String, maxEntries: Int?) -> Changelog? {
        guard let ops = traeDocOps(in: body) else { return nil }
        let versionRegex = try? NSRegularExpression(pattern: #"\bv?([0-9]+(?:\.[0-9]+){2,3})\b"#)

        var entries: [Changelog.Entry] = []
        var heading: String?
        var version: String?
        var items: [String] = []
        func close() {
            if let heading, let version, !items.isEmpty {
                entries.append(.init(version: version, date: heading, items: items))
            }
        }
        for line in traeDocLines(ops) {
            if line.isHeading {
                close()
                heading = line.text.isEmpty ? nil : line.text
                version = nil
                items = []
                continue
            }
            guard heading != nil, !line.text.isEmpty else { continue }
            if version == nil, !line.isList, let versionRegex {
                let range = NSRange(line.text.startIndex..., in: line.text)
                if let last = versionRegex.matches(in: line.text, range: range).last,
                   let r = Range(last.range(at: 1), in: line.text) {
                    version = String(line.text[r])
                    continue
                }
            }
            items.append(line.text)
        }
        close()
        if let cap = maxEntries { entries = Array(entries.prefix(cap)) }
        return entries.isEmpty ? nil : Changelog(entries: entries)
    }

    /// The `ops` of the changelog document in `window._ROUTER_DATA`. The page
    /// carries other deltas (each callout box is one) and the same document twice
    /// (`loaderData.layout` and `loaderData.$`), so: the longest one that has an
    /// `h2` line.
    private static func traeDocOps(in body: String) -> [[String: Any]]? {
        let marker = "window._ROUTER_DATA = "
        guard let start = body.range(of: marker),
              let end = body.range(of: "</script>", range: start.upperBound..<body.endIndex)
        else { return nil }
        var json = body[start.upperBound..<end.lowerBound]
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if json.hasSuffix(";") { json.removeLast() }
        guard let root = try? JSONSerialization.jsonObject(with: Data(json.utf8)) else { return nil }

        var best: [[String: Any]]?
        func walk(_ node: Any) {
            if let dict = node as? [String: Any] {
                if let ops = dict["ops"] as? [[String: Any]], ops.count > (best?.count ?? 0),
                   ops.contains(where: { ($0["attributes"] as? [String: Any])?["heading"] as? String == "h2" }) {
                    best = ops
                }
                for value in dict.values { walk(value) }
            } else if let array = node as? [Any] {
                for value in array { walk(value) }
            }
        }
        walk(root)
        return best
    }

    private struct TraeDocLine {
        let isHeading: Bool
        let isList: Bool
        let text: String
    }

    private static func traeDocLines(_ ops: [[String: Any]]) -> [TraeDocLine] {
        var lines: [TraeDocLine] = []
        var marker: [String: Any] = [:]
        var text = ""
        for op in ops {
            guard var insert = op["insert"] as? String else { continue }
            let attributes = op["attributes"] as? [String: Any] ?? [:]
            if insert == "*", attributes["lmkr"] != nil {
                marker = attributes
                continue
            }
            if let meta = attributes["dataMetaBlockProps"] as? String {
                let props = (try? JSONSerialization.jsonObject(with: Data(meta.utf8)))
                    .flatMap { ($0 as? [String: Any])?["props"] as? [String: Any] }
                insert = props?["title"] as? String ?? ""
            }
            let pieces = insert.components(separatedBy: "\n")
            for (index, piece) in pieces.enumerated() {
                text += piece
                guard index < pieces.count - 1 else { break }
                lines.append(TraeDocLine(
                    isHeading: marker["heading"] as? String == "h2",
                    isList: marker["list"] != nil,
                    text: text.trimmingCharacters(in: .whitespacesAndNewlines)))
                marker = [:]
                text = ""
            }
        }
        return lines
    }

    // MARK: - GitHub Desktop (central.github.com/deployments/desktop/desktop/changelog.json)

    /// The feed is a flat JSON array, newest-first, of `{name, notes, pub_date,
    /// version}` — `notes` is already an array of one-line strings (each keeping the
    /// vendor's own `[Fixed]`/`[Added]`/`[Improved]` prefix and trailing `- #issue`),
    /// so there is no markdown to split or clean, just JSON strings to decode as-is.
    /// `name` is always empty in practice and unused. Stable and beta are two
    /// separate URLs (`?env=beta` on the same host), not one document with a
    /// per-channel key, so unlike Warp this decoder takes no `channel` — the two
    /// `ChangelogRecipe`s just point at different endpoints and share this format.
    private struct GitHubDesktopEntry: Decodable {
        let notes: [String]?
        let pubDate: String?
        let version: String?
        enum CodingKeys: String, CodingKey {
            case notes
            case pubDate = "pub_date"
            case version
        }
    }

    static func decodeGitHubDesktop(_ body: String, maxEntries: Int?) -> Changelog? {
        guard let data = body.data(using: .utf8),
              let feed = try? JSONDecoder().decode([GitHubDesktopEntry].self, from: data),
              !feed.isEmpty
        else { return nil }

        var entries: [Changelog.Entry] = []
        for entry in feed {
            guard let version = entry.version, !version.isEmpty else { continue }
            let items = (entry.notes ?? []).filter { !$0.isEmpty }
            guard !items.isEmpty else { continue }
            entries.append(.init(
                version: version, date: isoDay(entry.pubDate), items: items))
            if let cap = maxEntries, entries.count >= cap { break }
        }
        return entries.isEmpty ? nil : Changelog(entries: entries)
    }

    // MARK: - Postman (mkt.cdn.postman.com/www-next/release-notes/app-release-notes.json)

    /// Top-level shape: `{"notes": [{version, content, createdAt}, ...]}`, newest
    /// first. `content` is markdown; we deliberately do NOT run it through
    /// `bulletItems` — the prior regex path left markdown syntax (`**bold**`,
    /// `[text](url)`) verbatim in the rendered items, and this recipe's item text
    /// must not change shape out from under that, only stop being truncated.
    private struct PostmanFeed: Decodable {
        let notes: [PostmanNote]
    }
    private struct PostmanNote: Decodable {
        let version: String?
        let content: String?
        let createdAt: String?
    }

    static func decodePostman(_ body: String, maxEntries: Int?) -> Changelog? {
        guard let data = body.data(using: .utf8),
              let feed = try? JSONDecoder().decode(PostmanFeed.self, from: data)
        else { return nil }

        var entries: [Changelog.Entry] = []
        for note in feed.notes {
            guard let version = note.version?.trimmingCharacters(in: .whitespaces),
                  !version.isEmpty
            else { continue }
            let items = postmanItems(from: note.content)
            guard !items.isEmpty else { continue }
            entries.append(.init(
                version: version, date: postmanDate(note.createdAt), items: items))
            if let cap = maxEntries, entries.count >= cap { break }
        }
        return entries.isEmpty ? nil : Changelog(entries: entries)
    }

    /// Reproduces, line-for-line, what the old regex itemPattern
    /// (`\r\n(?:####\s+)?(?!##|\r\n|\w+ \d+, \d{4})(?<item>[^\\]{10,})`) picked out
    /// of the *escaped* JSON text — but working on the real, decoded markdown, so a
    /// line containing an escaped quote is no longer cut off at the backslash.
    /// Per line:
    ///   - blank lines are dropped (this also eats the trailing `\r\n\r\n` and, for
    ///     older entries, absorbs the plain-`\n` line separator the same way);
    ///   - a `#### ` feature-heading prefix is stripped but the heading text is KEPT
    ///     as an item (the old pattern's optional non-capturing group did the same);
    ///   - any other line starting with `##` (a `##`/`###` document/section heading)
    ///     is skipped entirely;
    ///   - a line that IS (or starts with) a "Month D, YYYY" date stamp is skipped —
    ///     this is the "## Postman X.Y.Z" / date pair at the top of every entry;
    ///   - anything left under 10 characters is dropped (matches the old pattern's
    ///     `{10,}` floor, there to filter stray short fragments);
    ///   - everything else is kept as-is, including leading `- ` list markers and
    ///     inline markdown syntax.
    static func postmanItems(from content: String?) -> [String] {
        guard let content else { return [] }
        // NOTE: split on `Character.isNewline`, not `separator: "\n"`. Swift
        // Strings treat "\r\n" as a SINGLE Character (one grapheme cluster) that
        // is not equal to the standalone "\n" Character — so `split(separator:
        // "\n")` does not split inside it at all, and a whole `\r\n`-separated
        // body comes back as one giant "line". `isNewline` recognizes "\n", "\r",
        // and the "\r\n" cluster alike, so both this recipe's current (`\r\n`)
        // and legacy (`\n`) entries split the same way. (Caught by running this
        // against a real 4-entry feed slice in the regression test below — three
        // of the four entries silently produced zero items before this fix.)
        return content
            .split(omittingEmptySubsequences: false, whereSeparator: { $0.isNewline })
            .compactMap { rawLine -> String? in
                var line = String(rawLine)
                if line.isEmpty { return nil }
                if line.hasPrefix("#### ") {
                    line = String(line.dropFirst(5))
                } else if line.hasPrefix("##") {
                    return nil
                }
                if postmanIsDateLine(line) { return nil }
                // Trim/collapse BEFORE the length floor, not after. The regex path
                // ended in `ChangelogExtractor.clean` → `collapseWhitespace`, so its
                // `{10,}` quantifier counted the raw match but the *stored* item was
                // normalized. Skipping this left 129 lines of today's feed with
                // trailing spaces and 23 with internal double spaces — invisible in
                // most renderings but a real diff against the old output — and made
                // the floor measure untrimmed length, so a line of eleven spaces
                // would have become a blank bullet where the old path dropped it.
                let cleaned = ChangelogExtractor.collapseWhitespace(line)
                guard cleaned.count >= 10 else { return nil }
                return cleaned
            }
    }

    /// True when `line` begins with a "Month D, YYYY" stamp (e.g. "August 21,
    /// 2026"), the exact date line Postman prints under the "## Postman X.Y.Z"
    /// title. A prefix match, not a whole-line match — matching the old regex's
    /// negative lookahead, which only asserted the pattern at the start.
    static func postmanIsDateLine(_ line: String) -> Bool {
        line.range(of: #"^\w+ \d+, \d{4}"#, options: .regularExpression) != nil
    }

    /// `2026-08-19` from `2026-08-19T06:06:19.000Z` — the leading `YYYY-MM-DD` the
    /// old regex's `[^"T]+` capture also stopped at.
    static func postmanDate(_ raw: String?) -> String? {
        guard let raw else { return nil }
        if let t = raw.firstIndex(of: "T") { return String(raw[raw.startIndex..<t]) }
        return raw.isEmpty ? nil : raw
    }

    // MARK: - Zed (api.github.com/repos/zed-industries/zed/releases)

    /// One element of the GitHub Releases API array. Only the fields we use;
    /// everything else (assets, author, reactions, …) is ignored by Decodable.
    private struct ZedRelease: Decodable {
        let tagName: String
        let prerelease: Bool
        let publishedAt: String?
        let body: String?
        enum CodingKeys: String, CodingKey {
            case tagName = "tag_name"
            case prerelease
            case publishedAt = "published_at"
            case body
        }
    }

    /// `prerelease` is the channel split: Zed's Preview builds tag as
    /// `vX.Y.Z-pre` and always carry `prerelease: true`, Stable never does
    /// (confirmed 1:1 with the tag suffix across 100 sampled releases — no
    /// exceptions). The list is already newest-first, so filtering by channel
    /// preserves that order; no re-sort needed (unlike Warp's unordered map).
    static func decodeZedGitHubReleases(
        _ body: String, channel: ReleaseChannel, maxEntries: Int?, skipSections: [String] = []
    ) -> Changelog? {
        guard let data = body.data(using: .utf8),
              let releases = try? JSONDecoder().decode([ZedRelease].self, from: data)
        else { return nil }

        let wantsPrerelease = channel == .preview
        var entries: [Changelog.Entry] = []
        for release in releases where release.prerelease == wantsPrerelease {
            guard let body = release.body, !body.isEmpty else { continue }
            let version = zedDisplayVersion(fromTag: release.tagName)
            let date = release.publishedAt.map { String($0.prefix(10)) }
            // Reuse the same parser GitHub-release version detection already
            // uses for a single release's notes (`GitHubMarkdownParser`), rather
            // than a second bespoke bullet-extractor for the same markdown shape.
            // `GitHubMarkdownParser` covers the bullet-less shape itself now (its
            // prose pass) — Zed ships such releases, 1 of the newest 100 today
            // (`v1.5.3-pre`, "No public-facing changes in this release."), and a
            // Preview user sitting on exactly that build must still find an entry
            // for their own version. That used to be a Zed-only fallback here;
            // it belongs in the parser, where every GitHub-sourced app gets it.
            guard let parsed = GitHubMarkdownParser.parse(
                    body: body, version: version, date: date, skipSections: skipSections),
                  let entry = parsed.entries.first
            else { continue }
            entries.append(entry)
            if let cap = maxEntries, entries.count >= cap { break }
        }
        guard !entries.isEmpty else { return nil }
        return Changelog(entries: entries, itemSyntax: .markdown)
    }

    // MARK: - Alcove (api.tryalcove.com/changelog)

    /// `{updated, entries:[{version, description, minors:[{version, date, note,
    /// features[], fixes[]}]}]}` — majors, each holding its point releases. Public
    /// and unauthenticated, unlike the rest of that host: the update endpoint next
    /// to it is license-gated (see `AlcoveUpdateSource`), this one is not.
    ///
    /// Flattened to one entry per MINOR, because the minor is what a user is
    /// offered and what their row shows (1.7.9 today, matching this feed's newest).
    /// The major's `description` is deliberately dropped — it describes a release
    /// line, not the release in front of you, and repeating it under every point
    /// release would bury the actual changes.
    ///
    /// `features` and `fixes` are labelled in place, the same way
    /// `decodeWeChatDevTools` folds its category titles in: the distinction is real
    /// and the flat item list is the only place left to carry it.
    static func decodeAlcoveChangelog(_ body: String, maxEntries: Int?) -> Changelog? {
        guard let data = body.data(using: .utf8),
              let feed = try? JSONDecoder().decode(AlcoveFeed.self, from: data)
        else { return nil }

        var entries: [Changelog.Entry] = []
        for major in feed.entries ?? [] {
            for minor in major.minors ?? [] {
                guard let version = minor.version?.trimmingCharacters(in: .whitespaces),
                      !version.isEmpty else { continue }
                var items: [String] = []
                if let note = minor.note?.trimmingCharacters(in: .whitespaces), !note.isEmpty {
                    items.append(note)
                }
                for (label, lines) in [("Features", minor.features), ("Fixes", minor.fixes)] {
                    let clean = (lines ?? []).map { $0.trimmingCharacters(in: .whitespaces) }
                        .filter { !$0.isEmpty }
                    guard !clean.isEmpty else { continue }
                    items.append(label)
                    items.append(contentsOf: clean)
                }
                guard !items.isEmpty else { continue }
                entries.append(.init(version: version, date: minor.date, items: items))
                if let cap = maxEntries, entries.count >= cap { return Changelog(entries: entries) }
            }
        }
        return entries.isEmpty ? nil : Changelog(entries: entries)
    }

    private struct AlcoveFeed: Decodable {
        let entries: [AlcoveMajor]?
    }
    private struct AlcoveMajor: Decodable {
        let minors: [AlcoveMinor]?
    }
    private struct AlcoveMinor: Decodable {
        let version: String?
        /// Already human-readable ("30 Jun 2026") and shown as-is — the rail's date
        /// formatter normalizes ISO-8601 and otherwise prints what it is given.
        let date: String?
        let note: String?
        let features: [String]?
        let fixes: [String]?
    }

    // MARK: - Plain GitHub releases (api.github.com/repos/<owner>/<repo>/releases)

    /// Decode a GitHub releases array into one entry per release on the requested
    /// track, newest first, using the same `GitHubMarkdownParser` the GitHub
    /// version source uses — so a release body renders identically no matter which
    /// way we arrived at it.
    ///
    /// GitHub's `prerelease` flag is the track split, and `channel` says which side
    /// of it to read. `nil` — a `.gitHubReleases` recipe that registers no channel
    /// — means stable only, and is the behavior this
    /// decoder has always had: offering a prerelease's notes beside a stable
    /// install would describe a build the user was never shown. A recipe that DOES
    /// name a channel is opting into the other side, and must only do so for a
    /// channel the vendor actually publishes as GitHub prereleases; `.stable` on a
    /// recipe means the same thing as `nil` here.
    ///
    /// A release whose body yields nothing at all (empty, or only a checksum block)
    /// is skipped rather than shown as a bare version heading — but a body of plain
    /// sentences is NOT, since the parser's prose pass covers those.
    static func decodeGitHubReleases(
        _ body: String, channel: ReleaseChannel? = nil, maxEntries: Int?,
        skipSections: [String] = [], includesPromotedStable: Bool = false,
        tagPattern: String? = nil, ordersByPublishedDate: Bool = false,
        rankedAssetRule: GitHubReleaseRule? = nil,
        rewritingBody rewrite: ((_ body: String, _ version: String) -> String)? = nil,
        fallbackEntry: ((_ body: String, _ version: String, _ date: String?) -> Changelog.Entry?)? = nil
    ) -> Changelog? {
        let data = Data(body.utf8)
        var releases: [GitHubRelease]
        if let rule = rankedAssetRule {
            // Keep the image, state and notes on the same release. A duplicate
            // tag must not lend its assets to another row.
            releases = GitHubReleasesSource.releases(from: data, list: true).compactMap { row in
                guard row.hasExplicitReleaseState, !rule.taggedMacImages(in: row).isEmpty else { return nil }
                return GitHubRelease(tagName: row.tag, prerelease: row.isPrerelease, draft: row.isDraft,
                                     publishedAt: row.publishedAt, body: row.body)
            }
            releases.sort { VersionComparator.isNewer(stripLeadingV($0.tagName), than: stripLeadingV($1.tagName)) }
        } else {
            guard let decoded = try? JSONDecoder().decode([GitHubRelease].self, from: data) else { return nil }
            releases = decoded
        }
        // `published_at` is ISO 8601 in UTC with a fixed width, so it orders as
        // text. Stable: releases with the same (or no) date keep the list's order.
        if ordersByPublishedDate {
            releases = releases.enumerated().sorted { a, b in
                let pa = a.element.publishedAt ?? "", pb = b.element.publishedAt ?? ""
                return pa != pb ? pa > pb : a.offset < b.offset
            }.map(\.element)
        }

        // Compiled once for the whole feed, not once per release: a GitHub page is
        // 40 releases and the pattern is the same for every one of them. An
        // unusable pattern returns nil here for the same reason it used to skip
        // every release and fall out of the loop with no entries.
        let tagRegex: NSRegularExpression?
        if let tagPattern {
            guard let compiled = try? NSRegularExpression(pattern: tagPattern) else { return nil }
            tagRegex = compiled
        } else {
            tagRegex = nil
        }

        let wantsPrerelease = channel != nil && channel != .stable
        // A stable channel never sees previews. A non-stable one sees previews,
        // plus — where the vendor's previews graduate into the same numbering
        // rather than running a parallel train — the releases that graduated.
        func wanted(_ release: GitHubRelease) -> Bool {
            if release.prerelease == wantsPrerelease { return true }
            return wantsPrerelease && includesPromotedStable && !release.prerelease
        }
        var entries: [Changelog.Entry] = []
        for release in releases where wanted(release) && !release.draft {
            guard let raw = release.body, !raw.isEmpty else { continue }
            // A monorepo's Releases carry several products; `tagPattern` says which
            // rows are this app's and where its version sits in the tag. Without
            // one, every row is this app's and the tag IS the version — the shape
            // every recipe before Cline relies on. See `ChangelogRecipe.tagPattern`.
            let version: String
            if let tagRegex {
                guard let captured = taggedVersion(release.tagName, regex: tagRegex)
                else { continue }
                version = captured
            } else {
                version = stripLeadingV(release.tagName)
            }
            guard !version.isEmpty else { continue }
            let date = isoDay(release.publishedAt)
            let notes = rewrite?(raw, version) ?? raw
            let parsed = GitHubMarkdownParser.parse(
                body: notes, version: version, date: date, skipSections: skipSections)
            guard let entry = parsed?.entries.first ?? fallbackEntry?(notes, version, date)
            else { continue }
            entries.append(entry)
            if let cap = maxEntries, entries.count >= cap { break }
        }
        guard !entries.isEmpty else { return nil }
        return Changelog(entries: entries, itemSyntax: .markdown)
    }

    /// This app's version as `regex` reads it out of `tag`, or nil when the tag
    /// belongs to another product in the same repo.
    ///
    /// Capture group 1 is the version when the pattern has one; a group-less
    /// pattern is a pure filter and the tag is read the unfiltered way. Anchoring
    /// is the caller's job — `NSRegularExpression` matches anywhere, so an
    /// unanchored `desktop-v(...)` would also accept `preview-desktop-v1.2.3`.
    private static func taggedVersion(_ tag: String, regex: NSRegularExpression) -> String? {
        let range = NSRange(tag.startIndex..., in: tag)
        guard let m = regex.firstMatch(in: tag, range: range) else { return nil }
        guard m.numberOfRanges > 1, let g = Range(m.range(at: 1), in: tag)
        else { return stripLeadingV(tag) }
        return String(tag[g])
    }

    /// `v0.1.12` → `0.1.12`. Only a leading `v`, and only when a digit follows, so
    /// a tag that legitimately starts with a letter (`version-2`) is left alone.
    private static func stripLeadingV(_ tag: String) -> String {
        guard tag.count > 1, tag.hasPrefix("v"),
              let second = tag.dropFirst().first, second.isNumber
        else { return tag }
        return String(tag.dropFirst())
    }

    private struct GitHubRelease: Decodable {
        let tagName: String
        let prerelease: Bool
        let draft: Bool
        let publishedAt: String?
        let body: String?
        enum CodingKeys: String, CodingKey {
            case tagName = "tag_name"
            case prerelease, draft
            case publishedAt = "published_at"
            case body
        }
    }

    /// `v1.17.0-pre` → `1.17.0`, `v1.16.1` → `1.16.1`: drop the leading `v` and
    /// the `-pre` suffix so the rail version matches the installed
    /// `CFBundleShortVersionString`, which is what `GitHubReleaseRule`'s
    /// `versionPattern` (`v([0-9]+\.[0-9]+\.[0-9]+)-pre`) already extracts for
    /// Preview and what the tag is verbatim (minus `v`) for Stable.
    static func zedDisplayVersion(fromTag tag: String) -> String {
        var v = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
        if v.hasSuffix("-pre") { v = String(v.dropLast(4)) }
        return v
    }

    // MARK: - SunLogin/AweSun (client-webapi.oray.com/softwares/…)

    /// Top-level shape we care about: a `logs` array, one object per release,
    /// already newest-first in the document (verified against the live feed
    /// 2026-08-21: entries ran 2026-08-05 → 2024-07-08 in that order).
    private struct SunLoginFeed: Decodable {
        let logs: [SunLoginLogEntry]
    }
    /// One release. `logs` (yes, same name as the array) is a fixed
    /// `<ol><li>version</li><li>item</li>…</ol>` HTML fragment; `updatedate` is a
    /// `YYYY-MM-DD HH:mm:ss` timestamp.
    private struct SunLoginLogEntry: Decodable {
        /// Optional, like every other field every decoder in this file declares.
        /// Non-optional here would make a single `"logs": null` anywhere in the
        /// array throw out of `JSONDecoder.decode`, returning nil for the WHOLE
        /// feed and dropping the user back to the embedded web page — where the
        /// regex this replaced would simply have skipped that one entry. The
        /// file's own contract is "an entry with no usable notes yields fewer
        /// entries", not "yields none".
        let logs: String?
        let updatedate: String?
    }

    static func decodeSunLogin(_ body: String, maxEntries: Int?) -> Changelog? {
        guard let data = body.data(using: .utf8),
              let feed = try? JSONDecoder().decode(SunLoginFeed.self, from: data)
        else { return nil }

        var entries: [Changelog.Entry] = []
        for entry in feed.logs {
            guard let logs = entry.logs else { continue }
            let (version, items) = sunLoginParseLogHTML(logs)
            guard let version, !items.isEmpty else { continue }
            entries.append(.init(
                version: version,
                date: isoDay(entry.updatedate),
                items: items))
            if let cap = maxEntries, entries.count >= cap { break }
        }
        return entries.isEmpty ? nil : Changelog(entries: entries)
    }

    /// Split one entry's `<ol><li>…</li>…</ol>` fragment into (version, items):
    /// the first `<li>` names the version, every subsequent `<li>` is one change
    /// line. JSONDecoder has already resolved the JSON string's `\uXXXX`/`\/`
    /// escapes by the time this runs, so the fragment is plain HTML with real
    /// UTF-8 text and unescaped slashes — no entity/unicode decoding needed here.
    ///
    /// Each `<li>`'s inner text goes through the same `stripTags` → `decodeEntities`
    /// → `collapseWhitespace` the retired recipe's defaults applied, so a nested
    /// `<b>`/`<a>` or an `&amp;` renders as text rather than as markup. (The
    /// JetBrains decoder alongside this one already does; this was the odd sibling
    /// out. Today's payload has neither, so it is a robustness fix, not a visible
    /// one.)
    static func sunLoginParseLogHTML(_ html: String) -> (version: String?, items: [String]) {
        guard let regex = try? NSRegularExpression(
            pattern: #"<li>(.*?)</li>"#, options: [.dotMatchesLineSeparators])
        else { return (nil, []) }
        let ns = html as NSString
        let lines = regex.matches(in: html, range: NSRange(location: 0, length: ns.length))
            .compactMap { match -> String? in
                guard match.numberOfRanges > 1 else { return nil }
                let raw = ns.substring(with: match.range(at: 1))
                let s = ChangelogExtractor.collapseWhitespace(
                    ChangelogExtractor.decodeEntities(
                        ChangelogExtractor.stripTags(raw)))
                return s.isEmpty ? nil : s
            }
        guard let version = lines.first else { return (nil, []) }
        return (version, Array(lines.dropFirst()))
    }

    // MARK: - JetBrains product releases
    // (data.services.jetbrains.com/products/releases?code=<CODE>)

    /// One release from the feed. Verified against the live `IIU` (IntelliJ IDEA)
    /// and `TBA` (Toolbox App) endpoints: both return `{"<CODE>": [ {…}, … ]}` —
    /// exactly one top-level key — with each element carrying `date` (already
    /// plain `YYYY-MM-DD`, no parsing needed), `version` (marketing string, e.g.
    /// "2026.2.1" / "3.7.2"), and `whatsnew` (release-notes HTML). `build` is
    /// read only for Air (`AIR`), whose `version` is the two-part train
    /// ("262.834") shared by several builds while the installed app reports the
    /// full build ("262.834.44"). Fields present in the real response but unused
    /// here (`type`, `downloads`, `patches`, `notesLink`,
    /// `uninstallFeedbackLinks`, …) are simply omitted — `Decodable` ignores keys
    /// a struct doesn't declare.
    private struct JetBrainsRelease: Decodable {
        let date: String?
        let version: String?
        let build: String?
        let whatsnew: String?
    }

    /// The array is NOT a global newest-first-by-date sort — verified against both
    /// live feeds: entries group by major-version branch (descending), and only
    /// within a branch by date (descending). So IntelliJ IDEA's `2026.1.5` patch
    /// (dated 2026-08-12) sits AFTER `2026.2.1` (dated 2026-08-10) in the array,
    /// because 2026.1 is the older branch — even though 2026.1.5 is objectively the
    /// more recently published file. That's the vendor's own "current branch first"
    /// intent (matches what jetbrains.com/idea/whatsnew shows), so entries are kept
    /// in document order rather than re-sorted by date.
    static func decodeJetBrainsProductReleases(_ body: String, maxEntries: Int?) -> Changelog? {
        guard let data = body.data(using: .utf8),
              let root = try? JSONDecoder().decode([String: [JetBrainsRelease]].self, from: data),
              let releases = root.first?.value
        else { return nil }
        let code = root.first?.key ?? ""

        var entries: [Changelog.Entry] = []
        for release in releases {
            guard let version = (code == "AIR" ? release.build : release.version)?
                    .trimmingCharacters(in: .whitespaces),
                  !version.isEmpty,
                  let whatsnew = release.whatsnew, !whatsnew.isEmpty
            else { continue }
            let items = jetBrainsItems(from: whatsnew, code: code)
            guard !items.isEmpty else { continue }
            let title = code == "AIR" ? jetBrainsHeadline(in: whatsnew) : nil
            entries.append(.init(title: title, version: version, date: release.date, items: items))
            if let cap = maxEntries, entries.count >= cap { break }
        }
        return entries.isEmpty ? nil : Changelog(entries: entries)
    }

    /// Extract discrete change lines from one release's `whatsnew` HTML.
    ///
    /// IntelliJ IDEA (`IIU`) documents are standalone: the lead `<p>` is always
    /// boilerplate ("IntelliJ IDEA X is out with…") and the trailing `<p>` is
    /// always a "Get more details in our blog post" pointer, so only `<li>`
    /// bullets are discrete changes. A hotfix release with no `<li>` at all (its
    /// only content is prose `<p>`, e.g. 2026.2.0.1, or just a "see the release
    /// notes" pointer, e.g. 2026.1.5) yields zero items and is skipped — same as
    /// the regex recipe this replaces did.
    ///
    /// Toolbox App (`TBA`) documents are CUMULATIVE: one entry concatenates its
    /// own `<li>` bullets with the full prior minor release's write-up as `<h3>`/
    /// `<h4>` headings each followed by a `<p>` description, ending in a "See the
    /// full list of release notes…" `<p>` footer. Headings aren't matched by this
    /// sweep (only `<li>`/`<p>`), so both tags count as items; only that trailing
    /// footer paragraph is dropped.
    ///
    /// Air (`AIR`) documents are an optional `<h4>` headline (taken as the entry
    /// title by `jetBrainsHeadline`, never an item) then either `<ul><li>` bullets
    /// or plain `<p>` prose for small fixes, so both tags count. Nearly every one
    /// closes on a "Share your feedback with us via the issue tracker…" paragraph
    /// (sometimes "Learn more about Air… and share your feedback…"); any `<p>`
    /// carrying that phrase is dropped.
    static func jetBrainsItems(from whatsnew: String, code: String) -> [String] {
        let tags = code == "TBA" || code == "AIR" ? "li|p" : "li"
        guard let regex = try? NSRegularExpression(
            pattern: "<(\(tags))>(.*?)</\\1>",
            options: [.caseInsensitive, .dotMatchesLineSeparators])
        else { return [] }
        let ns = whatsnew as NSString
        var items: [String] = []
        for match in regex.matches(in: whatsnew, range: NSRange(location: 0, length: ns.length)) {
            guard match.numberOfRanges > 2 else { continue }
            let raw = ns.substring(with: match.range(at: 2))
            if raw.range(
                of: #"^\s*See the full list"#, options: [.regularExpression, .caseInsensitive]
            ) != nil { continue }
            if code == "AIR",
               raw.range(of: "share your feedback", options: .caseInsensitive) != nil { continue }
            let cleaned = ChangelogExtractor.collapseWhitespace(
                ChangelogExtractor.decodeEntities(ChangelogExtractor.stripTags(raw)))
            if !cleaned.isEmpty { items.append(cleaned) }
        }
        return items
    }

    /// The first `<h4>` of a `whatsnew` document, as plain text — Air's release
    /// headline. Nil when there is none (small-fix releases are bare `<p>`s).
    static func jetBrainsHeadline(in whatsnew: String) -> String? {
        guard let range = whatsnew.range(
            of: #"<h4>(.*?)</h4>"#, options: [.regularExpression, .caseInsensitive])
        else { return nil }
        let inner = String(whatsnew[range].dropFirst(4).dropLast(5))
        let cleaned = ChangelogExtractor.collapseWhitespace(
            ChangelogExtractor.decodeEntities(ChangelogExtractor.stripTags(inner)))
        return cleaned.isEmpty ? nil : cleaned
    }
    // MARK: - Typeless (typeless.com/help/release-notes/macos)

    /// Typeless's release-notes page is a Next.js SSG page whose entire content is
    /// base64+gzip in `__NEXT_DATA__.props.pageProps.compressedData`. The
    /// decompressed JSON has had **two shapes**, and we accept both (`typelessNotes`):
    ///
    ///   - v3 (current, `pageProps.dataKey == "typeless-release-notes--v3--macos"`):
    ///     a flat ARRAY of `{version, date, platform, tags, features:[{title,
    ///     content}]}`, already one locale (the page is locale-scoped via
    ///     `pageProps.embeddedLangCode`).
    ///   - legacy: a MAP `<version> -> <locale> -> {version, date, …}`.
    ///
    /// `content` is markdown either way (a leading `![](url)` illustration then
    /// prose paragraphs). Neither shape guarantees order, so we sort
    /// semver-descending. Single channel — no channel arg.
    private struct TypelessNote: Decodable {
        let version: String?
        let date: String?
        let features: [TypelessFeature]?
    }
    private struct TypelessFeature: Decodable {
        let title: String?
        let content: String?
    }

    /// The most the `compressedData` payload may inflate to. The page is vendor
    /// controlled and DEFLATE turns a few hundred kilobytes into hundreds of
    /// megabytes (261 KB -> 256 MiB measured in the 2026-10-25 review). The real
    /// payload is 22 KB inflated (measured 2026-10-25), so this is ~700x headroom.
    static let typelessInflatedLimit = 16 * 1024 * 1024

    static func decodeTypeless(_ body: String, maxEntries: Int?) -> Changelog? {
        // 1. Pull the __NEXT_DATA__ blob, navigate to the compressed payload, and
        //    inflate it. JSONSerialization (not Decodable) for the navigation — the
        //    surrounding document is huge and we only want one deep string.
        guard let nextData = extractNextData(body),
              let root = try? JSONSerialization.jsonObject(with: Data(nextData.utf8)) as? [String: Any],
              let props = root["props"] as? [String: Any],
              let pageProps = props["pageProps"] as? [String: Any],
              let compressed = pageProps["compressedData"] as? String,
              let gz = Data(base64Encoded: compressed),
              let json = GzipDecode.decompress(gz, limit: typelessInflatedLimit),
              let notes = typelessNotes(from: json)
        else { return nil }

        var entries: [Changelog.Entry] = []
        for (key, note) in notes {
            let features = note.features ?? []
            let single = features.count == 1
            var blocks: [Changelog.Entry.Block] = []
            var items: [String] = []
            for feature in features {
                // With multiple features, fold each title in as a heading note; a
                // lone feature's title rides on the Entry instead (see below).
                if !single, let t = feature.title?.trimmingCharacters(in: .whitespaces), !t.isEmpty {
                    blocks.append(.note(t))
                    items.append(t)
                }
                // `whereSeparator`, not `separator: "\n"` — see `postmanItems` and
                // `bulletItems`: Swift treats "\r\n" as one Character that does not
                // equal "\n", so a CRLF body comes back as a single giant line and
                // every note after the first silently disappears.
                for line in (feature.content ?? "")
                    .split(omittingEmptySubsequences: true, whereSeparator: { $0.isNewline }) {
                    let s = line.trimmingCharacters(in: .whitespaces)
                    if s.isEmpty { continue }
                    if let url = imageURL(inMarkdownLine: s) {
                        blocks.append(.image(url))
                    } else if let text = bulletItems(from: s).first {
                        blocks.append(.note(text))
                        items.append(text)
                    }
                }
            }
            guard !blocks.isEmpty else { continue }

            entries.append(.init(
                title: single ? features.first?.title : nil,
                version: note.version ?? key,
                date: note.date,
                items: items,
                content: blocks))
            if let cap = maxEntries, entries.count >= cap { break }
        }
        return entries.isEmpty ? nil : Changelog(entries: entries)
    }

    /// The inflated payload as `(fallbackVersion, note)` pairs, newest-first, from
    /// whichever of Typeless's two shapes it turns out to be. The array form is tried
    /// first because it's what the site serves today; the map form is kept so an
    /// older cached/served payload still parses. nil when it's neither.
    ///
    /// `fallbackVersion` is the map's key (the array carries no key, so the note's own
    /// `version` is all there is) — used only when a note omits `version`.
    private static func typelessNotes(from json: Data) -> [(String, TypelessNote)]? {
        let decoder = JSONDecoder()
        if let list = try? decoder.decode([TypelessNote].self, from: json), !list.isEmpty {
            return list
                .map { ($0.version ?? "", $0) }
                .sorted { semverDescending($0.0, $1.0) }
        }
        if let map = try? decoder.decode([String: [String: TypelessNote]].self, from: json),
           !map.isEmpty {
            return map.keys.sorted { semverDescending($0, $1) }.compactMap { key in
                guard let locales = map[key], !locales.isEmpty else { return nil }
                // English when available; otherwise any locale (deterministically the
                // alphabetically-first) so a missing `en` never drops the entry.
                guard let note = locales["en"] ?? locales[locales.keys.sorted().first!]
                else { return nil }
                return (key, note)
            }
        }
        return nil
    }

    /// Extract the JSON text inside `<script id="__NEXT_DATA__" …>…</script>`.
    static func extractNextData(_ html: String) -> String? {
        guard let re = try? NSRegularExpression(
            pattern: #"<script id="__NEXT_DATA__"[^>]*>(.*?)</script>"#,
            options: [.dotMatchesLineSeparators]) else { return nil }
        let ns = html as NSString
        guard let m = re.firstMatch(in: html, range: NSRange(location: 0, length: ns.length)),
              m.numberOfRanges > 1 else { return nil }
        return ns.substring(with: m.range(at: 1))
    }

    /// When a whole markdown line is just an image (`![alt](url)`), return its URL.
    static func imageURL(inMarkdownLine line: String) -> URL? {
        guard let re = try? NSRegularExpression(pattern: #"^!\[[^\]]*\]\(([^)]+)\)$"#),
              let m = re.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
              m.numberOfRanges > 1,
              let r = Range(m.range(at: 1), in: line) else { return nil }
        return URL(string: String(line[r]))
    }

    /// Descending comparison of dotted numeric versions ("1.10.0" > "1.9.0"),
    /// missing trailing components treated as 0. Non-numeric components sort as 0.
    static func semverDescending(_ lhs: String, _ rhs: String) -> Bool {
        let a = lhs.split(separator: ".").map { Int($0) ?? 0 }
        let b = rhs.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(a.count, b.count) {
            let x = i < a.count ? a[i] : 0
            let y = i < b.count ? b[i] : 0
            if x != y { return x > y }
        }
        return false
    }

    // MARK: - Notion (notion.notion.site/api/v3/loadPageChunk)

    /// Notion's internal, unauthenticated page-rendering API — POSTed with a fixed
    /// page id (see `ChangelogRecipe.httpMethod`/`requestBody`) — for the desktop
    /// app's real "What's New" page
    /// (`notion.notion.site/What-s-New-Mac-Windows-…`), which carries actual build
    /// numbers (`v7.31.0`). Distinct from `www.notion.com/releases`, Notion's
    /// *product* announcement feed with no build numbers at all (see the
    /// `notion.id` recipe comment in `Recipes/notion-id.swift`) — that page answers a
    /// different question and is kept as a separate, channel-agnostic recipe.
    ///
    /// Shape: `recordMap.block` is a MAP keyed by block id, each entry wrapped
    /// `{value: {value: {...}}}` — note the DOUBLE `value`. Losing the inner layer
    /// yields every block's `type`/`properties` as nil silently (not a decode
    /// error), which looks exactly like "the page structure changed" rather than
    /// "wrong path" — confirmed by hand while building this decoder.
    ///
    /// The map's own iteration/key order is NOT the page's reading order (Swift
    /// dictionary order is unspecified, and nothing here guarantees the JSON's
    /// on-the-wire key order means anything either). The real order comes from the
    /// root `page`-type block's OWN `content: [id, id, …]` array, which lists every
    /// child block id in document order. We walk that array — filtering to ids
    /// actually present in this (paginated, `limit`-bounded) chunk — and group the
    /// blocks into releases:
    ///   `header` (title text is the version, "v7.31.0") → `text` (a "📅 Released
    ///   ‣ (macOS & Windows)" line whose `‣` is a real Notion date mention) → one
    ///   or more `bulleted_list` (the change lines), repeating until the next
    ///   `header`.
    ///
    /// Verified live 2026-08-22 against
    /// `https://notion.notion.site/What-s-New-Mac-Windows-5936dabc8dd6497895786c91b9d6f12a`
    /// via `loadPageChunk` (`pageId` = that page's id, `chunkNumber: 0, limit: 50`):
    /// 101 blocks (1 page + 24 header + 24 text + 52 bulleted_list), `content`-array
    /// order running v7.31.0 → v7.29.0 → v7.28.0 → … — newest first, matching the
    /// installed app's own version (from the vendor probe's `.redirectFilename`).
    private struct NotionPageChunk: Decodable {
        let recordMap: NotionRecordMap
    }
    private struct NotionRecordMap: Decodable {
        let block: [String: NotionBlockEnvelope]
    }
    private struct NotionBlockEnvelope: Decodable {
        let value: NotionValueWrapper
    }
    private struct NotionValueWrapper: Decodable {
        let value: NotionBlock
    }
    private struct NotionBlock: Decodable {
        let type: String?
        let properties: NotionProperties?
        /// Present only on the `page` block: every child block id, in reading order.
        let content: [String]?
    }
    private struct NotionProperties: Decodable {
        let title: [NotionTitleSegment]?
    }

    /// One `title` segment: `[text]` or `[text, [decoration, …]]`. Only the plain
    /// `text` and (when present) a date decoration's ISO day are extracted — rich
    /// formatting (bold/italic/links) is not reproduced, matching every other
    /// structured decoder's plain-text items.
    private struct NotionTitleSegment: Decodable {
        let text: String
        /// Set only when one of this segment's decorations is a date mention.
        let dateDay: String?

        init(from decoder: Decoder) throws {
            var container = try decoder.unkeyedContainer()
            text = try container.decode(String.self)
            guard !container.isAtEnd,
                  let decorations = try? container.decode([NotionDecoration].self)
            else {
                dateDay = nil
                return
            }
            dateDay = decorations.compactMap(\.dateDay).first
        }
    }

    /// One decoration entry: `[code]` or `[code, payload]`. Only the `"d"` (date
    /// mention) code's payload is consumed — a Notion date-mention object with a
    /// `start_date` of `YYYY-MM-DD` (optionally followed by a time-of-day, which we
    /// don't need). Every other code (bold `"b"`, italic `"i"`, link `"a"`, comment
    /// `"ce"`, user mention `"u"`, …) decodes its leading code string fine and is
    /// otherwise ignored — `dateDay` just stays nil for it.
    private struct NotionDecoration: Decodable {
        let dateDay: String?

        init(from decoder: Decoder) throws {
            var container = try decoder.unkeyedContainer()
            let code = try container.decode(String.self)
            guard code == "d", !container.isAtEnd else {
                dateDay = nil
                return
            }
            struct DateProps: Decodable {
                let startDate: String?
                enum CodingKeys: String, CodingKey { case startDate = "start_date" }
            }
            dateDay = (try? container.decode(DateProps.self))?.startDate
        }
    }

    /// The page the request body asks for — same literal as the recipe's
    /// `requestBody`, spelled in the dashed form the `recordMap.block` map keys
    /// use. Kept beside the decoder so the two cannot drift apart silently; a
    /// mismatch degrades to the type scan below rather than failing.
    static let notionPageID = "5936dabc-8dd6-4978-9578-6c91b9d6f12a"

    static func decodeNotionPageChunk(_ body: String, maxEntries: Int?) -> Changelog? {
        guard let data = body.data(using: .utf8),
              let chunk = try? JSONDecoder().decode(NotionPageChunk.self, from: data)
        else { return nil }
        let blocks = chunk.recordMap.block
        // The reading order lives on the page block's own `content` array, NOT on
        // the surrounding map's key order (see the doc comment above) — so find
        // that one block first rather than iterating `blocks` directly.
        //
        // Looked up by id, not by `values.first(where: type == "page")`. Dictionary
        // iteration order is unspecified, so scanning for the first `page`-typed
        // block is only correct while the chunk contains exactly one — true of
        // today's response and of nothing guaranteed. The id is the one we asked
        // for in the request body, so it is the right block by construction.
        guard let page = blocks[notionPageID]?.value.value
            ?? blocks.values.first(where: { $0.value.value.type == "page" })?.value.value,
              let order = page.content
        else { return nil }

        var entries: [Changelog.Entry] = []
        var version: String?
        var date: String?
        var items: [String] = []

        func flush() {
            guard let v = version, !items.isEmpty else { return }
            entries.append(.init(version: v, date: date, items: items))
        }

        for id in order {
            guard let block = blocks[id]?.value.value else { continue }
            if block.type == "header" {
                flush()
                // Cap BEFORE starting a new entry, not after finishing it — an
                // entry-count check placed after processing every child block
                // would have already parsed one release too many.
                if let cap = maxEntries, entries.count >= cap {
                    version = nil  // so the trailing `flush()` below is a no-op
                    break
                }
                var v = notionText(block.properties?.title ?? [])
                    .trimmingCharacters(in: .whitespaces)
                if v.hasPrefix("v") { v = String(v.dropFirst()) }
                version = v
                date = nil
                items = []
                continue
            }
            // A stray text/bulleted_list block before the first header (shouldn't
            // happen on this page, but the page is fetched live) has nowhere to go.
            guard version != nil else { continue }
            switch block.type {
            case "text":
                // First date mention wins; the "📅 Released" line is the only
                // `text` block per release in every sample seen.
                if date == nil {
                    date = (block.properties?.title ?? []).compactMap(\.dateDay).first
                }
            case "bulleted_list":
                let line = notionText(block.properties?.title ?? [])
                    .trimmingCharacters(in: .whitespaces)
                if !line.isEmpty { items.append(line) }
            default:
                break
            }
        }
        flush()

        return entries.isEmpty ? nil : Changelog(entries: entries)
    }

    /// Join a title's segments' visible text, dropping the bare `‣` placeholder a
    /// mention (date/user/page/comment) renders as in the raw JSON — it carries no
    /// useful text of its own. (A date mention's real value is read separately, via
    /// `NotionTitleSegment.dateDay`; a user/page/comment mention has no plain-text
    /// substitute at all, so it is simply omitted rather than shown as a stray `‣`.)
    private static func notionText(_ segments: [NotionTitleSegment]) -> String {
        segments.map { $0.text == "‣" ? "" : $0.text }.joined()
    }

    // MARK: - Apple developer release notes (developer.apple.com DocC JSON)

    /// One release-notes page as DocC serves it. Every field is optional because
    /// this walks a document format, not a schema we control: an unrecognized
    /// block type decodes to a `type` and nothing else, and is skipped.
    private struct AppleDoc: Decodable {
        struct Metadata: Decodable { let title: String? }
        struct Section: Decodable {
            let kind: String?
            let content: [AppleBlock]?
        }
        struct Reference: Decodable { let title: String? }
        let metadata: Metadata?
        let primaryContentSections: [Section]?
        let references: [String: Reference]?
    }

    /// A content block. Only `heading`, `paragraph` and `unorderedList` carry
    /// notes on these pages; `codeListing` and `table` are skipped by omission.
    ///
    /// Every field is decoded with its own `try?` rather than the synthesized
    /// initializer, and that is not defensive habit — DocC reuses these key NAMES
    /// at other JSON types (a `links` block's `items` is an array of strings, not
    /// of objects). The synthesized decoder throws on the first such block, the
    /// outer `try?` swallows it, and the whole page becomes nil: a total silent
    /// loss where the intent is to skip one block. Per-field, an unrecognized
    /// block decodes to a `type` and nothing else, which `appleNotes` ignores.
    private struct AppleBlock: Decodable {
        struct ListItem: Decodable {
            let content: [AppleBlock]?
            init(from decoder: Decoder) throws {
                let c = try decoder.container(keyedBy: CodingKeys.self)
                content = (try? c.decodeIfPresent([AppleBlock].self, forKey: .content)) ?? nil
            }
            enum CodingKeys: String, CodingKey { case content }
        }
        let type: String?
        let level: Int?
        let text: String?
        let inlineContent: [AppleInline]?
        let items: [ListItem]?
        /// `aside` (a "Note:" callout) nests its blocks here.
        let content: [AppleBlock]?

        enum CodingKeys: String, CodingKey {
            case type, level, text, inlineContent, items, content
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            type = (try? c.decodeIfPresent(String.self, forKey: .type)) ?? nil
            level = (try? c.decodeIfPresent(Int.self, forKey: .level)) ?? nil
            text = (try? c.decodeIfPresent(String.self, forKey: .text)) ?? nil
            inlineContent =
                (try? c.decodeIfPresent([AppleInline].self, forKey: .inlineContent)) ?? nil
            items = (try? c.decodeIfPresent([ListItem].self, forKey: .items)) ?? nil
            content = (try? c.decodeIfPresent([AppleBlock].self, forKey: .content)) ?? nil
        }
    }

    /// A run inside a paragraph. `strong`/`emphasis` nest more runs; `reference`
    /// carries only an identifier, whose visible words live in the document's
    /// `references` table.
    private struct AppleInline: Decodable {
        let type: String?
        let text: String?
        let code: String?
        let identifier: String?
        let inlineContent: [AppleInline]?
    }

    /// Turn one Apple release-notes page into entries.
    ///
    /// The page is a changelog for a whole release *train*, not one build: the
    /// blocks before the first `## Updates in …` heading are the newest build's
    /// notes (the page title names it — "Xcode 27 Beta 6 Release Notes"), and each
    /// `Updates in …` heading opens the delta for one earlier build, newest first.
    /// A shipped release has no such headings and yields a single entry, which is
    /// the same code path with nothing to split on.
    ///
    /// Notes keep the section they were filed under, as `Topic · Kind: text`.
    /// That is not decoration: the level-4 heading is what separates "New
    /// Features" from "Known Issues", and a flat bullet list of Apple's notes
    /// reads every known issue as a feature. The kind's own `in Xcode 27 Beta 5`
    /// suffix is dropped — it repeats the entry the note is already under.
    ///
    /// No dates: the pages carry none. `publishedAt` for Xcode comes from
    /// `XcodeReleasesSource`, which deliberately refuses to invent a time of day.
    static func decodeAppleDeveloperReleaseNotes(
        _ body: String, maxEntries: Int?
    ) -> Changelog? {
        guard let data = body.data(using: .utf8),
              let doc = try? JSONDecoder().decode(AppleDoc.self, from: data),
              let blocks = (doc.primaryContentSections ?? [])
                  .first(where: { $0.kind == "content" })?.content
        else { return nil }

        let references = doc.references ?? [:]
        // "Xcode 27 Beta 6 Release Notes" → "Xcode 27 Beta 6". Kept with the
        // product word: it is how Apple labels the build, and `Verify`'s
        // changelog-lag check only compares version-SHAPED strings, so a label
        // cannot be misread as a version that trails the detected one.
        let pageTitle = (doc.metadata?.title ?? "")
            .replacingOccurrences(of: " Release Notes", with: "")
            .trimmingCharacters(in: .whitespaces)
        // Fail closed rather than half-open. The page title is the only thing that
        // names the newest build; without it `flush()` would drop that build's
        // notes and still return the older sections, so the pane would show a
        // complete-looking changelog that is missing the release the user is
        // actually on. Returning nil falls back to the vendor's page instead.
        guard !pageTitle.isEmpty else { return nil }

        var entries: [Changelog.Entry] = []
        var version = pageTitle
        var items: [String] = []
        var topic = ""
        var kind = ""

        func flush() {
            guard !version.isEmpty, !items.isEmpty else { return }
            entries.append(.init(version: version, date: nil, items: items))
        }

        for block in blocks {
            if block.type == "heading", let level = block.level {
                let text = (block.text ?? "").trimmingCharacters(in: .whitespaces)
                if level <= 2 {
                    if let updated = updatedBuild(from: text) {
                        flush()
                        // Cap before opening the next entry, so the notes of one
                        // release past the cap are never walked at all.
                        if let cap = maxEntries, entries.count >= cap { version = ""; break }
                        version = updated
                        items = []
                        // The heading that OPENED this entry is not a topic: a note
                        // filed before the section's first level-3 heading would
                        // otherwise read "Updates in Xcode 27 Beta 5: …" inside an
                        // entry already called "Xcode 27 Beta 5".
                        topic = ""
                    } else {
                        // "Overview" and any other level-2 heading belongs to the
                        // build already open — only `Updates in …` starts a new one.
                        topic = text == "Overview" ? "" : text
                    }
                    kind = ""
                } else if level == 3 {
                    topic = text
                    kind = ""
                } else {
                    kind = strippingBuildSuffix(text)
                }
                continue
            }
            for note in appleNotes(in: block, references: references) {
                let label = [topic, kind].filter { !$0.isEmpty }.joined(separator: " · ")
                items.append(label.isEmpty ? note : "\(label): \(note)")
            }
        }
        flush()

        return entries.isEmpty ? nil : Changelog(entries: entries)
    }

    /// The build a `## Updates in Xcode 27 Beta 5` heading opens, or nil for any
    /// other level-2 heading (`Overview`, and whatever else a future page adds).
    private static func updatedBuild(from heading: String) -> String? {
        let prefix = "Updates in "
        guard heading.hasPrefix(prefix) else { return nil }
        let build = heading.dropFirst(prefix.count).trimmingCharacters(in: .whitespaces)
        return build.isEmpty ? nil : build
    }

    /// `New Features in Xcode 27 Beta 5` → `New Features`. Inside an `Updates in …`
    /// section every kind heading repeats the build, which the entry already names.
    private static func strippingBuildSuffix(_ heading: String) -> String {
        guard let range = heading.range(of: " in Xcode ") else { return heading }
        return String(heading[heading.startIndex..<range.lowerBound])
    }

    /// Every note a block contributes, in document order: one per paragraph,
    /// walking into list items and asides. A list item whose content is several
    /// paragraphs (a fix plus its "Workaround:") becomes ONE note, because they
    /// are one bullet on Apple's page and splitting them strands the workaround.
    ///
    /// `codeListing` yields nothing, and that is a deliberate loss worth naming:
    /// 12 of the Xcode 27 page's bullets embed a snippet, and those bullets keep
    /// their prose and lose the code. Items are single-line strings that the pane
    /// renders as plain text, so a multi-line snippet folded into one would read
    /// as a run-on rather than as code.
    private static func appleNotes(
        in block: AppleBlock, references: [String: AppleDoc.Reference]
    ) -> [String] {
        switch block.type {
        case "paragraph":
            let text = appleInlineText(block.inlineContent ?? [], references: references)
                .trimmingCharacters(in: .whitespaces)
            return text.isEmpty ? [] : [text]
        case "unorderedList", "orderedList":
            return (block.items ?? []).compactMap { item in
                let text = (item.content ?? [])
                    .flatMap { appleNotes(in: $0, references: references) }
                    .joined(separator: " ")
                return text.isEmpty ? nil : text
            }
        case "aside":
            return (block.content ?? []).flatMap { appleNotes(in: $0, references: references) }
        default:
            return []
        }
    }

    /// Flatten a paragraph's runs into one string. `codeVoice` keeps its code as
    /// plain text (the same thing `stripTags` does to a `<code>` element on an
    /// HTML page), and a `reference` becomes the words the document's reference
    /// table gives it — "follow the How to reinstall macOS guide." rather than a
    /// sentence with a hole in it.
    private static func appleInlineText(
        _ runs: [AppleInline], references: [String: AppleDoc.Reference]
    ) -> String {
        runs.map { run in
            switch run.type {
            case "text": return run.text ?? ""
            case "codeVoice": return run.code ?? ""
            case "reference":
                return run.identifier.flatMap { references[$0]?.title } ?? ""
            default:
                return appleInlineText(run.inlineContent ?? [], references: references)
            }
        }.joined()
    }
}
