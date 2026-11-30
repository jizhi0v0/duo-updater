import Foundation

extension BrewCLIChangelog {
    func platformDocument(version: String, exact: String) -> BrewChangelogDocument? {
        switch self {
        case .cmake: return cmakeDocument(version: version, exact: exact)
        case .imagemagick: return imageMagickDocument(version: version, exact: exact)
        case .zig: return zigDocument(version: version, exact: exact)
        case .binutils: return binutilsDocument(version: version, exact: exact)
        default: return nil
        }
    }

    // Sphinx and Zig add a second link with a permalink glyph after the heading text.
    private static let chapterHeading = #"<h[23]\b[^>]*>\s*(?:<a\b[^>]*>)?(?<heading>.*?)(?:</a>\s*<a\b[^>]*>.*?</a>)?\s*</h[23]>"#
    private static let chapterListItem = #"<li\b[^>]*>(?<item>(?:(?!<li\b|</li>).)+?)</li>"#
    private static let chapterParagraph = #"<p\b[^>]*>(?<item>.*?)</p>"#

    private func cmakeDocument(version: String, exact: String) -> BrewChangelogDocument {
        let parts = version.split(separator: ".")
        let series = parts.prefix(2).joined(separator: ".")
        let address = "https://cmake.org/cmake/help/v\(series)/release/\(series).html"
        let index = "https://cmake.org/cmake/help/latest/release/index.html"
        let documentationEnd = #"<div\s+class="clearer"|</main>|</body>"#
        let updates = #"<(?:section|div)\b[^>]*\bid=["']updates["']"#

        if parts.count == 2 || (parts.count == 3 && parts.last == "0") {
            let exactSeries = NSRegularExpression.escapedPattern(for: series)
            return recipe(
                address, version: version,
                like: #"<h1\b[^>]*>\s*(?:<a\b[^>]*>)?CMake "# + exactSeries
                    + #" Release Notes(?:</a>)?(?:<a\b[^>]*>[^<]*</a>)?\s*</h1>"#
                    + #"(?:(?!"# + updates + "|" + documentationEnd + #").)*?(?=<h2\b)"#
                    + #"(?<body>.*?)(?="# + updates + "|" + documentationEnd + ")",
                items: [Self.chapterListItem, Self.chapterParagraph],
                headings: Self.chapterHeading, notFound: index)
        }

        return recipe(
            address, page: address + "#updates", version: version,
            like: updates + #"[^>]*>(?:(?!"# + documentationEnd + #").)*?"#
                + #"<h3\b[^>]*>\s*(?:<a\b[^>]*>)?"# + exact
                + #"(?:</a>)?(?:<a\b[^>]*>[^<]*</a>)?\s*</h3>(?<body>.*?)"#
                + #"(?=<h[1-3]\b|"# + documentationEnd + ")",
            items: [Self.chapterListItem, Self.chapterParagraph], notFound: index)
    }

    private func imageMagickDocument(version: String, exact: String) -> BrewChangelogDocument {
        // ImageMagick's GitHub release body is just the version. Its tagged
        // website can lag behind the release, so use the official site source.
        let page = URL(string: "https://imagemagick.org/changelog/")!
        let source = URL(string: "https://raw.githubusercontent.com/ImageMagick/Website/main/docs/changelog/index.md")!
        let entry = #"(?ms)^##[ \t]+\["# + exact
            + #"\]\([^\r\n)]+\)[ \t]+-[ \t]+(?<date>[0-9]{4}-[0-9]{2}-[0-9]{2})[ \t]*\r?\n"#
            + #"(?<body>.*?)(?=^##[ \t]|\z)"#
        return BrewChangelogDocument(source: source, page: page) { text in
            guard let regex = try? NSRegularExpression(pattern: entry),
                  let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
                  let date = Range(match.range(withName: "date"), in: text),
                  let body = Range(match.range(withName: "body"), in: text)
            else { return nil }
            return GitHubMarkdownParser.parse(body: String(text[body]), version: version, date: String(text[date]))
        }
    }

    private func zigDocument(version: String, exact: String) -> BrewChangelogDocument {
        let downloads = "https://ziglang.org/download/"
        // The download index lists exact release notes for these nonzero patch
        // releases. More recent point releases get a separate news post.
        let notesPatches: Set<String> = ["0.1.1", "0.7.1", "0.8.1", "0.9.1", "0.10.1", "0.15.1"]
        if version.hasSuffix(".0") || notesPatches.contains(version) {
            return recipe(
                downloads + "\(version)/release-notes.html", version: version,
                like: #"<h1\b[^>]*>\s*"# + exact + #" Release Notes\s*</h1>"#
                    + #".*?<h2\b[^>]*\bid=["']Table-of-Contents["'][^>]*>.*?</h2>.*?(?=<h2\b)"#
                    + #"(?<body>.*?)(?=<h2\b[^>]*\bid=["'](?:Roadmap|Thank-You-[^"']+)["']|</body>)"#,
                items: [#"<(?<tag>p|li)\b[^>]*>(?<item>(?:(?!<li\b|</\k<tag>>).)+?)</\k<tag>>"#],
                headings: Self.chapterHeading, notFound: downloads, missingNotes: downloads)
        }

        return recipe(
            "https://ziglang.org/news/\(version)-released/", version: version,
            like: #"<h1\b[^>]*>\s*"# + exact + #" Released\s*</h1>\s*"#
                + #"<h3\b[^>]*>\s*(?<date>[^<]+)</h3>(?<body>.*?)(?=</?div\b|</body>)"#,
            items: [#"<p\b[^>]*>(?!\s*<a\b[^>]*\bhref=["'](?:https://ziglang\.org)?/download/)(?<item>.*?)</p>"#],
            notFound: downloads, missingNotes: downloads)
    }

    private func binutilsDocument(version: String, exact: String) -> BrewChangelogDocument {
        // GNU tagged 2.46.0 as binutils-2_46, with the heading "Changes in 2.46".
        let release = version.split(separator: ".").count == 3 && version.hasSuffix(".0")
            ? String(version.dropLast(2)) : version
        let exactRelease = release == version ? exact : NSRegularExpression.escapedPattern(for: release)
        let tag = release.replacingOccurrences(of: ".", with: "_")
        let page = "https://gnu.googlesource.com/binutils-gdb/+/refs/tags/binutils-\(tag)/binutils/NEWS"
        let project = "https://sourceware.org/binutils/"
        let fallback = version == "2.46.1"
            ? "https://sourceware.org/pipermail/binutils/2026-June/149568.html" : project
        let notes = recipe(
            page + "?format=TEXT", page: page, version: version,
            like: #"(?m)^Changes in "# + exactRelease + #":[ \t]*\r?$\n(?<body>.*?)(?=^Changes in |\z)"#,
            items: [#"(?m)^\*[ \t]+(?<item>[^\r\n]+(?:\r?\n[ \t]+\S[^\r\n]*)*)"#],
            html: false, notFound: fallback, missingNotes: fallback)
        // Gitiles serves base64. The NEWS file covers the binary utilities
        // component, while the assembler and linker have separate NEWS files.
        return BrewChangelogDocument(source: notes.source, page: notes.page,
                                     notFoundPage: notes.notFoundPage, missingNotesPage: notes.missingNotesPage) { text in
            guard let data = Data(base64Encoded: text.trimmingCharacters(in: .whitespacesAndNewlines)),
                  let decoded = String(data: data, encoding: .utf8),
                  let entry = notes.parse(decoded)?.entries.first
            else { return nil }
            return Changelog(entries: [
                .init(title: "Binary Tools (binutils)", version: entry.version, date: entry.date, items: entry.items),
            ])
        }
    }
}
