import Foundation

enum BrewSocatChangelog {
    private static let origin = "https://sources.debian.org"
    static let index = URL(string: origin + "/api/src/socat/")!
    private static let packagePage = URL(string: origin + "/src/socat/")!

    private struct Package: Decodable {
        struct Version: Decodable {
            let area: String
            let version: String
        }

        let package: String
        let versions: [Version]
    }

    static func release(version: String, session: URLSession) async -> FormulaRelease {
        let fallback = FormulaRelease(changelog: nil, pageURL: packagePage)
        guard version.wholeMatch(of: /[0-9]+(?:\.[0-9]+)+/) != nil,
              let data = await fetch(index, session: session),
              let catalog = try? JSONDecoder().decode(Package.self, from: data),
              catalog.package == "socat",
              let revision = debianVersion(for: version, in: catalog),
              !Task.isCancelled
        else { return fallback }

        // The upstream file can relabel old entries in later releases. Fetch
        // the file packaged for this upstream version, rather than /latest/.
        let source = URL(string: origin + "/data/main/s/socat/\(revision)/CHANGES")!
        let page = URL(string: origin + "/src/socat/\(revision)/CHANGES/")!
        guard let notes = await fetch(source, session: session) else { return fallback }
        let changelog = await offCooperativePool {
            parse(String(decoding: notes, as: UTF8.self), version: version, source: source)
        }
        guard let changelog else { return fallback }
        return FormulaRelease(changelog: changelog, pageURL: page)
    }

    private static func debianVersion(for version: String, in catalog: Package) -> String? {
        let prefix = version + "-"
        return catalog.versions.first { row in
            row.area == "main" && row.version.hasPrefix(prefix)
                && row.version.dropFirst(prefix.count).wholeMatch(of: /[0-9][A-Za-z0-9.+~]*/) != nil
        }?.version
    }

    private static func fetch(_ url: URL, session: URLSession) async -> Data? {
        var request = URLRequest(url: url)
        request.cachePolicy = URLRequest.versionFeedCachePolicy
        request.timeoutInterval = 15
        request.setValue("DuoUpdater/0.1", forHTTPHeaderField: "User-Agent")
        guard let (data, response) = try? await session.countedData(for: request, purpose: .changelog),
              let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              http.url == url
        else { return nil }
        return data
    }

    private static func parse(_ text: String, version: String, source: URL) -> Changelog? {
        let exact = NSRegularExpression.escapedPattern(for: version)
        let heading = #"#{3,}[ \t]+V[ \t]+"#
        let recipe = ChangelogRecipe(
            bundleID: "socat", source: source,
            entryPattern: #"(?m)^\uFEFF?"# + heading + exact + #":[ \t]*\r?\n(?<body>.*?)(?=^"# + heading + #"|\z)"#,
            itemPatterns: [#"(?m)^[ \t]+(?<item>\S[^\r\n]*(?:\r?\n[ \t]+\S[^\r\n]*)*)"#],
            stripTags: false, decodeEntities: false, maxEntries: 1, versionFromTemplate: true,
            headingPattern: #"(?m)^(?<heading>[A-Za-z][A-Za-z &/-]*):[ \t]*(?=\r?\n|\z)"#)
        return ChangelogExtractor.extract(from: text, using: recipe, version: version)
    }
}
