import Foundation

/// Azul publishes release notes for multiple JDK lines and editions together.
/// Homebrew's casks ship the Community Availability JDKs without JavaFX.
enum BrewZuluChangelog {
    static func document(version: String) -> BrewChangelogDocument? {
        guard let match = version.wholeMatch(of: /(([0-9]+)(?:\.[0-9]+)+),([0-9]+(?:\.[0-9]+)+)/)
        else { return nil }
        let jdk = String(match.1)
        let major = String(match.2)
        let build = String(match.3)
        guard build.split(separator: ".", maxSplits: 1).first == Substring(major) else { return nil }

        let source = URL(string: "https://docs.azul.com/core/release-notes")!
        let page = URL(string: "https://docs.azul.com/core/release-notes#fixed-issues")!
        let history = URL(string: "https://docs.azul.com/core/version-search")!
        return BrewChangelogDocument(source: source, page: page, notFoundPage: history, missingNotesPage: history) { html in
            parse(html, version: version, jdk: jdk, major: major, build: build)
        }
    }

    private static func parse(_ html: String, version: String, jdk: String, major: String, build: String) -> Changelog? {
        // Match the installed pair in the first and third columns of Release
        // Details. The remaining columns describe its base release and JavaFX.
        let communityBuild = #"(?:^|\s)"# + NSRegularExpression.escapedPattern(for: build) + #"\s*\(CA\)(?=\s|$)"#
        guard let release = tableRows(in: html, after: "release-details").first(where: { row in
            row.count >= 3 && row[0].range(of: communityBuild, options: .regularExpression) != nil
                && row[2].split(separator: "+", maxSplits: 1).first == Substring(jdk)
        }) else { return nil }

        // Azul labels security fixes CPU and the additional fixes PSU. A PSU
        // build includes both sets, including on the monthly CSPU releases.
        let updateTypes = Set(release[1].matches(of: /\b(?:CPU|PSU)\b/).map { String($0.output) })
        guard updateTypes.count == 1 else { return nil }
        let includesPSU = updateTypes.contains("PSU")
        let security = tableRows(in: html, after: "fixed-common-vulnerabilities-and-exposures").compactMap { row -> String? in
            guard row.count >= 4, row[1].wholeMatch(of: /CVE-[0-9]{4}-[0-9]+/) != nil,
                  versions(row[2]).contains(major), appliesOnMac(row[3])
            else { return nil }
            return row[3].isEmpty ? row[1] : "\(row[1]) (\(row[3]))"
        }

        let sections = [
            ("Security fixes", security + fixes(in: html, after: "non-cve-security-fixes", major: major, includesPSU: includesPSU)),
            ("OpenJDK fixes and enhancements", fixes(in: html, after: "openjdk-fixes-enhancements", major: major, includesPSU: includesPSU)),
            ("Azul Zulu fixes and enhancements", fixes(in: html, after: "zulu-fixes-enhancements", major: major, includesPSU: includesPSU)),
        ].filter { !$0.1.isEmpty }
        guard !sections.isEmpty else { return nil }
        let date = html.firstMatch(of: /([A-Z][a-z]+ [0-9]{1,2}, [0-9]{4}) - Revision\b/).map { String($0.1) }
        let items = sections.flatMap { $0.1 }
        let content = sections.flatMap { heading, notes -> [Changelog.Entry.Block] in
            [.heading(heading)] + notes.map(Changelog.Entry.Block.note)
        }
        return Changelog(entries: [.init(version: version, date: date, items: items, content: content)])
    }

    private static func fixes(in html: String, after heading: String, major: String, includesPSU: Bool) -> [String] {
        tableRows(in: html, after: heading).compactMap { row in
            guard row.count >= 4, row[0].wholeMatch(of: /(?:JDK|ZULU)-[0-9]+/) != nil,
                  versions(row[1]).contains(major), !row[2].isEmpty, appliesOnMac(row[2])
            else { return nil }
            let updateTypes = row[3].split { $0 == "," || $0 == "/" }.map { $0.trimmingCharacters(in: .whitespaces) }
            guard updateTypes.contains("CPU") || (includesPSU && updateTypes.contains("PSU")) else { return nil }
            return "\(row[2]) (\(row[0]))"
        }
    }

    private static func versions(_ cell: String) -> [String] {
        cell.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
    }

    private static func appliesOnMac(_ text: String) -> Bool {
        // Some JavaFX rows appear in the ordinary JDK table as well.
        guard text.firstMatch(of: /(?i)\b(?:OpenJFX|JavaFX|JFX)\b/) == nil else { return false }
        if text.firstMatch(of: /(?i)\b(?:macOS|Darwin|Apple Silicon)\b/) != nil { return true }
        // The table has no OS column. Drop entries explicitly described as
        // platform-specific rather than guessing the scope of unmarked rows.
        return text.firstMatch(of: /(?i)\[(?:Windows|Linux|Solaris|AIX)\]|\b(?:on|for) (?:Windows|Linux|Solaris|AIX|Graviton)\b|\b(?:Windows MSI|32-bit builds)\b/) == nil
    }

    private static func tableRows(in html: String, after heading: String) -> [[String]] {
        let table = #"<h[23]\b[^>]*\bid=["']"# + heading
            + #"["'][^>]*>(?:(?!<h[23]\b).)*?<table\b[^>]*>(.*?)</table>"#
        guard let cells = captures(table, in: html).first else { return [] }
        return captures(#"<tr\b[^>]*>(.*?)</tr>"#, in: String(cells)).map { row in
            captures(#"<td\b[^>]*>(.*?)</td>"#, in: String(row)).map { cell in
                ChangelogExtractor.decodeEntities(ChangelogExtractor.stripTags(String(cell)))
                    .split(whereSeparator: \.isWhitespace).joined(separator: " ")
            }
        }
    }

    private static func captures(_ pattern: String, in text: String) -> [Substring] {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.dotMatchesLineSeparators, .caseInsensitive])
        else { return [] }
        return regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { match in
            Range(match.range(at: 1), in: text).map { text[$0] }
        }
    }
}
