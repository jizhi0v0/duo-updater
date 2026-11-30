import Foundation

/// Python's patch archives include earlier releases. Managed rows read their
/// own minor line from one archive, while Homebrew reads one exact release.
struct CPythonChangelog {
    let version: String
    private let minor: String
    private let freeThreaded: Bool

    init?(version: String) {
        // pyenv's free-threaded builds use a trailing "t"; the docs use the
        // same version as the regular build.
        guard let patch = DefinitionLines.Patch(version), patch.release.hasPrefix("3.") else { return nil }
        self.version = patch.release
        self.minor = patch.release.split(separator: ".").prefix(2).joined(separator: ".")
        self.freeThreaded = patch.version.hasSuffix("t")
    }

    var source: URL {
        URL(string: "https://docs.python.org/release/\(version)/whatsnew/changelog.html")!
    }

    // Sphinx notes can contain a sublist followed by more paragraphs. Keep
    // the child items inside the outer match so its trailing text survives.
    private static let listItemPattern: String = {
        let text = #"[^<]++|<(?!/?li\b)"#
        let child = #"<li\b[^>]*>(?:"# + text + #")*+</li>"#
        return #"<li\b[^>]*>(?<item>(?:"# + text + "|" + child + #")*+)</li>"#
    }()

    func parse(_ html: String, includeHistory: Bool = false) -> Changelog? {
        let versionPattern = includeHistory
            ? NSRegularExpression.escapedPattern(for: minor) + #"\.[0-9]+"#
            : NSRegularExpression.escapedPattern(for: version)
        // Match the actual release headings, since the TOC repeats them as
        // links. The next heading ends each section, including alpha and beta.
        let recipe = ChangelogRecipe(
            bundleID: "cpython", source: source,
            entryPattern: #"<h2\b[^>]*>\s*Python (?<version>"# + versionPattern
                + #")(?: (?:final|(?<title>release candidate [0-9]+)))?(?:<a\b[^>]*>[^<]*</a>)?</h2>\s*"#
                + #"(?:<p><em>Release date:\s*(?<date>[^<]+)</em></p>)?"#
                + #"(?<body>.*?)(?=<h2\b|</(?:main|article|body)>|\z)"#,
            itemPatterns: [Self.listItemPattern, #"<p\b[^>]*>(?<item>.*?)</p>"#],
            decodeEntities: false,
            maxEntries: nil,
            headingPattern: #"<h3\b[^>]*>\s*(?<heading>[^<]+)"#)
        guard let log = ChangelogExtractor.extract(from: html, using: recipe) else { return nil }
        // A maintenance release can ship changes documented in its release
        // candidate. Keep those under the official stage heading in the final
        // entry, so the workbench's installed/available versions still match.
        let candidates = Dictionary(grouping: log.entries.filter { $0.title != nil }, by: \.version)
        let finals = log.entries.filter { $0.title == nil }.map { final in
            let stages = candidates[final.version] ?? []
            var content = final.content
            if !stages.isEmpty {
                content = Self.blocks(final)
                for stage in stages {
                    if let title = stage.title { content.append(.heading("Python \(final.version) \(title)")) }
                    content.append(contentsOf: Self.blocks(stage))
                }
            }
            return Changelog.Entry(
                version: freeThreaded ? final.version + "t" : final.version, date: final.date.map(Self.decodeHTMLText),
                items: (final.items + stages.flatMap(\.items)).map(Self.decodeHTMLText), content: content.map {
                    switch $0 {
                    case .heading(let text): return .heading(Self.decodeHTMLText(text))
                    case .note(let text): return .note(Self.decodeHTMLText(text))
                    case .image: return $0
                    }
                })
        }
        return finals.isEmpty ? nil : Changelog(entries: finals)
    }

    private static func blocks(_ entry: Changelog.Entry) -> [Changelog.Entry.Block] {
        entry.content.isEmpty ? entry.items.map(Changelog.Entry.Block.note) : entry.content
    }

    private static func decodeHTMLText(_ text: String) -> String {
        // The generic recipe decoder also reads JSON escapes. Python's
        // changelog names literal escapes such as \u2028 in code examples.
        ChangelogExtractor.collapseWhitespace(ChangelogExtractor.decodeHTMLEntities(text))
    }

    static func archive(installed: String?, latest: String?) -> Self? {
        // A manager's catalog can lag behind the installed patch. Use the
        // newer archive so the installed version always has a chance to appear.
        [installed, latest].compactMap { $0.flatMap(Self.init(version:)) }
            .max { VersionComparator.compare($0.version, $1.version) == .orderedAscending }
    }

    func fetch(force: Bool) async throws -> Changelog {
        var request = URLRequest(url: source)
        request.cachePolicy = force ? .reloadIgnoringLocalCacheData : URLRequest.versionFeedCachePolicy
        request.timeoutInterval = 30
        request.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.updates.countedData(for: request, purpose: .changelog)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            if http.statusCode == 404 { return Changelog(entries: []) }
            throw CLIToolReleaseNotesError.status(http, url: source)
        }
        let parsed = await offCooperativePool {
            parse(String(decoding: data, as: UTF8.self), includeHistory: true)
        }
        guard let parsed else { throw CLIToolReleaseNotesError.noSections }
        return parsed
    }
}
