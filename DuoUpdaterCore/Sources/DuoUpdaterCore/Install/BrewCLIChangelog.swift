import Foundation

struct BrewChangelogDocument {
    let source: URL
    let page: URL
    var notFoundPage: URL? = nil
    var missingNotesPage: URL? = nil
    let parse: @Sendable (String) -> Changelog?
}

/// Official notes whose versions or files aren't exposed in the formula's
/// GitHub Releases metadata. The formula service owns requests and caching.
enum BrewCLIChangelog: String {
    case curl, go, exiftool, nmap, mtr, upx, mitmproxy
    case bun, ffmpeg, tmux
    case librsvg, wget, potrace, automake, poppler, iperf
    case cmake, imagemagick, zig, socat, openJDK
    case binutils = "x86_64-linux-gnu-binutils"
    case androidPlatformTools = "android-platform-tools"

    var kind: BrewOutdatedFormula.Kind {
        switch self {
        case .androidPlatformTools, .mitmproxy: return .cask
        default: return .formula
        }
    }

    func document(version: String) -> BrewChangelogDocument? {
        let validVersion: Bool
        switch self {
        case .tmux: validVersion = version.wholeMatch(of: /[0-9]+(?:\.[0-9]+)+[a-z]?/) != nil
        case .imagemagick: validVersion = version.wholeMatch(of: /[0-9]+(?:\.[0-9]+)+(?:-[0-9]+)?/) != nil
        default: validVersion = version.wholeMatch(of: /[0-9]+(?:\.[0-9]+)+/) != nil
        }
        guard validVersion else { return nil }
        let exact = NSRegularExpression.escapedPattern(for: version)
        switch self {
        case .librsvg, .wget, .potrace, .automake, .poppler, .iperf:
            return traditionalDocument(version: version, exact: exact)
        case .cmake, .imagemagick, .zig, .binutils:
            return platformDocument(version: version, exact: exact)
        case .openJDK:
            return openJDKDocument(version: version, exact: exact)
        case .socat:
            return socatDocument(version: version, exact: exact)
        case .bun:
            return bunDocument(version: version)
        case .ffmpeg:
            // Patch releases are recorded in the tagged branch's Changelog.
            // The 2.8 branch omits the "version" prefix on patch headings.
            // 4.4's section first appears in its 4.4.1 maintenance tag.
            let tag = version == "4.4" ? "n4.4.1" : "n\(version)"
            return recipe(
                "https://raw.githubusercontent.com/FFmpeg/FFmpeg/\(tag)/Changelog",
                page: "https://github.com/FFmpeg/FFmpeg/blob/\(tag)/Changelog", version: version,
                like: #"(?m)^(?:version )?"# + exact + #":[ \t]*\r?$\n"#
                    + #"(?<body>.*?)(?=^version |^[0-9]+(?:\.[0-9]+)+:[ \t]*\r?$|\z)"#,
                items: [#"(?m)^(?:-[ \t]+|[ \t](?!(?:Bump|Update) for ))(?<item>\S[^\r\n]*(?:\r?\n[ \t]{2,}\S[^\r\n]*)*)"#],
                html: false, notFound: "https://ffmpeg.org/download.html#releases")
        case .tmux:
            return recipe(
                "https://raw.githubusercontent.com/tmux/tmux/\(version)/CHANGES",
                page: "https://github.com/tmux/tmux/blob/\(version)/CHANGES", version: version,
                like: #"(?im)^CHANGE[SD] FROM \S+ TO "# + exact
                    + #"(?:,?[ \t]+(?<date>[0-9]{1,2} [A-Za-z]+ [0-9]{4}))?[ \t]*\r?$\n"#
                    + #"(?<body>.*?)(?=^CHANGE[SD] FROM |\z)"#,
                items: [#"(?m)^(?:\*|[ \t]+-)[ \t]+(?<item>\S[^\r\n]*"#
                    + #"(?:\r?\n(?:[ \t]*\r?\n)?(?![ \t]+[-*][ \t])[ \t]+\S[^\r\n]*)*)"#],
                html: false, notFound: "https://github.com/tmux/tmux/releases")
        case .curl:
            return recipe(
                "https://curl.se/ch/\(version).html", version: version,
                like: #"<h1>\s*Changes in "# + exact + #"\s*-\s*(?<date>[^<]+)</h1>(?<body>.*?)(?=<h2\b|</main>)"#,
                items: [Self.listItem], headings: #"<p>\s*(?<heading>Changes|Bugfixes):\s*<ul\b"#,
                notFound: "https://curl.se/changes.html")
        case .go:
            return goDocument(version: version, exact: exact)
        case .exiftool:
            // The tagged history retains this release even after the live page
            // moves older entries to an archive. The HTML uses unclosed <li>s.
            return recipe(
                "https://raw.githubusercontent.com/exiftool/exiftool/\(version)/html/history.html",
                page: "https://github.com/exiftool/exiftool/blob/\(version)/html/history.html", version: version,
                like: #"<a\s+name=['"]v"# + exact + #"['"]>\s*<b>(?<date>[^<]+?)\s*-\s*Version [^<]+</b></a>"#
                    + #"(?<body>.*?)(?=<a\s+name=['"]v[0-9]|<hr\b|</body>)"#,
                items: [Self.listItem], notFound: "https://exiftool.org/history.html")
        case .nmap:
            return recipe(
                "https://nmap.org/changelog.html", page: "https://nmap.org/changelog.html#\(version)", version: version,
                like: #"<h3\s+class="nmap-version">\s*Nmap "# + exact
                    + #"\s*\[(?<date>[^\]]+)\].*?</h3>(?<body>.*?)(?=<h3\b|</body>)"#,
                items: [Self.listItem])
        case .androidPlatformTools:
            return recipe(
                "https://developer.android.com/tools/releases/platform-tools?hl=en", version: version,
                like: #"<h[34]\b[^>]*>\s*"# + exact
                    + #"(?:\s*\((?<date>[^)]+)\))?\s*</h[34]>(?<body>.*?)(?=<h[234]\b|</article>)"#,
                items: [#"<li\b[^>]*>(?<item>(?:(?!<li\b|</li>).)+?)</li>"#, Self.paragraph],
                headings: #"<(?:p|li)>\s*<strong>(?<heading>[^<]+?)\s*:?\s*</strong>\s*(?:</p>|(?=<ul\b))"#)
        case .mitmproxy:
            return mitmproxyDocument(version: version, exact: exact)
        case .mtr:
            return recipe(
                "https://raw.githubusercontent.com/traviscross/mtr/v\(version)/NEWS",
                page: "https://github.com/traviscross/mtr/blob/v\(version)/NEWS", version: version,
                like: #"(?m)^V"# + exact + #"[ \t]*\r?$\n(?<body>.*?)(?=^V[0-9]+\.|\z)"#,
                items: [#"(?m)^[ \t]{6,}(?!Merge\b)(?<item>\S[^\r\n]*)"#], html: false)
        case .upx:
            return recipe(
                "https://raw.githubusercontent.com/upx/upx/v\(version)/NEWS",
                page: "https://github.com/upx/upx/blob/v\(version)/NEWS", version: version,
                like: #"(?m)^Changes in "# + exact + #"\s*\((?<date>[^)]+)\):(?<body>.*?)(?=^Changes in |\z)"#,
                items: [#"(?m)^  \*[ \t]+(?<item>[^\r\n]+(?:\r?\n[ \t]{4,}\S[^\r\n]*)*)"#], html: false)
        }
    }

    private static let listItem = #"<li\b[^>]*>(?<item>.*?)(?=<li\b|</li>|</ul>)"#
    private static let paragraph = #"<p\b[^>]*>(?<item>.*?)</p>"#

    private func socatDocument(version: String, exact: String) -> BrewChangelogDocument {
        // Debian Sources mirrors the upstream CHANGES file verbatim. The
        // project's HTTPS Git server gives URLSession a browser challenge.
        let address = "https://sources.debian.org/src/socat/latest/CHANGES/"
        let notes = recipe(
            address, version: version,
            like: #"(?m)^#{3,}[ \t]+V[ \t]+"# + exact
                + #":[ \t]*$\n(?<body>.*?)(?=^#{3,}[ \t]+V[ \t]+|\z)"#,
            items: [#"(?m)^[ \t]+(?<item>\S[^\r\n]*(?:\n[ \t]+\S[^\r\n]*)*)"#],
            headings: #"(?m)^(?<heading>[A-Za-z][A-Za-z &/-]*):[ \t]*$"#,
            html: false, missingNotes: "https://sources.debian.org/src/socat/")
        return BrewChangelogDocument(
            source: notes.source, page: notes.page, missingNotesPage: notes.missingNotesPage
        ) { html in
            let pattern = #"(?s)<code\b[^>]*\bid="sourcecode"[^>]*>(?<text>.*?)</code>"#
            guard let regex = try? NSRegularExpression(pattern: pattern),
                  let match = regex.firstMatch(in: html, range: NSRange(html.startIndex..., in: html)),
                  let text = Range(match.range(withName: "text"), in: html)
            else { return nil }
            let plain = ChangelogExtractor.decodeHTMLEntities(ChangelogExtractor.stripTags(String(html[text])))
            return notes.parse(plain.replacingOccurrences(of: "\r\n", with: "\n"))
        }
    }

    private func bunDocument(version: String) -> BrewChangelogDocument {
        // The 1.x series releases use a short blog slug. 0.x retains the
        // trailing patch in its URL even when the RSS title says "Bun v0.5".
        let parts = version.split(separator: ".")
        let minorRelease = parts.count == 3 && parts.last == "0"
        let shortVersion = minorRelease ? parts.prefix(2).joined(separator: ".") : version
        let slug = parts.first == "0" ? version : shortVersion
        let titleVersion = NSRegularExpression.escapedPattern(for: shortVersion) + (minorRelease ? #"(?:\.0)?"# : "")
        return recipe(
            "https://bun.com/rss.xml", page: "https://bun.com/blog/bun-v\(slug)", version: version,
            like: #"<item>\s*<title>Bun v?"# + titleVersion + #"</title>\s*<link>[^<]*</link>\s*<guid>[^<]*</guid>\s*"#
                + #"<description>(?<body>(?:(?!</?item>).)*?)</description>\s*"#
                + #"<pubDate>[A-Za-z]{3}, (?<date>[0-9]{1,2} [A-Za-z]{3} [0-9]{4})[^<]*</pubDate>\s*</item>"#,
            items: [#"\A(?<item>.+)\z"#],
            missingNotes: "https://github.com/oven-sh/bun/releases/tag/bun-v\(version)")
    }

    /// GitHub-only Bun releases can put a short note next to the installer
    /// template. Remove the labelled command blocks before parsing that prose.
    static func bunGitHubNotesBody(_ body: String) -> String {
        let commands = #"(?im)^(?:To install\b|To upgrade\b|Windows:)[^\r\n]*\r?\n"#
            + #"[ \t]*```[^\r\n]*\r?\n[\s\S]*?^```[ \t]*\r?$"#
        return body
            .replacingOccurrences(of: commands, with: "", options: .regularExpression)
            .replacingOccurrences(
                of: #"(?im)^#{1,6}[ \t]+Thanks to [0-9]+ contributors?!?[ \t]*\r?$"#,
                with: "### Contributors", options: .regularExpression)
    }

    private func goDocument(version: String, exact: String) -> BrewChangelogDocument {
        let history = "https://go.dev/doc/devel/release"
        let components = version.split(separator: ".")
        if components.count == 3, components.last == "0" {
            let line = components.prefix(2).joined(separator: ".")
            let identifier = NSRegularExpression.escapedPattern(for: line)
            return recipe(
                "https://go.dev/doc/go\(line)", version: version,
                like: #"<h1>\s*Go "# + identifier + #" Release Notes\s*</h1>(?<body>.*?)</article>"#,
                items: [#"<(?<tag>p|li)\b[^>]*>(?<item>(?:(?!<li\b|</\k<tag>>).)+?)</\k<tag>>"#],
                headings: #"<h[23]\b[^>]*>(?<heading>.*?)</h[23]>"#, notFound: history)
        }
        return recipe(
            history, page: history + "#go" + version, version: version,
            like: #"<p\s+id="go"# + exact + #"">\s*go"# + exact
                + #"\s*\(released\s+(?<date>[0-9-]+)\)\s*(?<body>.*?)</p>"#,
            items: [#"\A(?<item>.+)\z"#])
    }

    private func mitmproxyDocument(version: String, exact: String) -> BrewChangelogDocument {
        let source = URL(string: "https://raw.githubusercontent.com/mitmproxy/mitmproxy/v\(version)/CHANGELOG.md")!
        let page = URL(string: "https://github.com/mitmproxy/mitmproxy/blob/v\(version)/CHANGELOG.md")!
        let pattern = #"(?ms)^## ([^:\n]+): mitmproxy "# + exact + #"[ \t]*\r?$\n(.*?)(?=^## |\z)"#
        return BrewChangelogDocument(source: source, page: page) { text in
            guard let regex = try? NSRegularExpression(pattern: pattern),
                  let section = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
                  let date = Range(section.range(at: 1), in: text), let body = Range(section.range(at: 2), in: text)
            else { return nil }
            return GitHubMarkdownParser.parse(body: String(text[body]), version: version, date: String(text[date]))
        }
    }

    func recipe(
        _ address: String, page: String? = nil, version: String, like entry: String, items: [String],
        headings: String? = nil, html: Bool = true, notFound: String? = nil, missingNotes: String? = nil
    ) -> BrewChangelogDocument {
        let source = URL(string: address)!
        let recipe = ChangelogRecipe(
            bundleID: rawValue, source: source, entryPattern: entry, itemPatterns: items,
            stripTags: html, decodeEntities: html, maxEntries: 1, versionFromTemplate: true,
            headingPattern: headings)
        return BrewChangelogDocument(source: source, page: page.flatMap(URL.init(string:)) ?? source,
                                     notFoundPage: notFound.flatMap(URL.init(string:)),
                                     missingNotesPage: missingNotes.flatMap(URL.init(string:))) { text in
            ChangelogExtractor.extract(from: text, using: recipe, version: version)
        }
    }
}
