import Foundation

struct BrewChangelogDocument {
    let source: URL
    let page: URL
    var notFoundPage: URL? = nil
    let parse: @Sendable (String) -> Changelog?
}

/// Official notes whose versions or files aren't exposed in the formula's
/// GitHub Releases metadata. The formula service owns requests and caching.
enum BrewCLIChangelog: String {
    case curl, go, exiftool, nmap, mtr, upx, mitmproxy
    case androidPlatformTools = "android-platform-tools"

    var kind: BrewOutdatedFormula.Kind {
        switch self {
        case .androidPlatformTools, .mitmproxy: return .cask
        default: return .formula
        }
    }

    func document(version: String) -> BrewChangelogDocument? {
        guard version.wholeMatch(of: /[0-9]+(?:\.[0-9]+)+/) != nil else { return nil }
        let exact = NSRegularExpression.escapedPattern(for: version)
        switch self {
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

    private func recipe(
        _ address: String, page: String? = nil, version: String, like entry: String, items: [String],
        headings: String? = nil, html: Bool = true, notFound: String? = nil
    ) -> BrewChangelogDocument {
        let source = URL(string: address)!
        let recipe = ChangelogRecipe(
            bundleID: rawValue, source: source, entryPattern: entry, itemPatterns: items,
            stripTags: html, decodeEntities: html, maxEntries: 1, versionFromTemplate: true,
            headingPattern: headings)
        return BrewChangelogDocument(source: source, page: page.flatMap(URL.init(string:)) ?? source,
                                     notFoundPage: notFound.flatMap(URL.init(string:))) { text in
            ChangelogExtractor.extract(from: text, using: recipe, version: version)
        }
    }
}
