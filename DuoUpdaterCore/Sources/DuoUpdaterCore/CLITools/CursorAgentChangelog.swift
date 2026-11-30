import Foundation

enum CursorAgentChangelog {
    static let source = URL(string: "https://cursor.com/docs/release-notes/rss.xml")!
    private static let contentNamespace = "http://purl.org/rss/1.0/modules/content/"
    private static let titlePrefix = "Cursor CLI: "

    /// Cursor's feed mixes products and uses the content module for the full notes.
    /// Its CLI headings name calendar days, without the installer build hash.
    static func parse(_ data: Data) -> Changelog? {
        guard let document = try? XMLDocument(data: data, options: [.nodeLoadExternalEntitiesNever]),
              let items = try? document.nodes(forXPath: "/rss/channel/item") as? [XMLElement]
        else { return nil }

        var entries: [Changelog.Entry] = []
        var versions: Set<String> = []
        for item in items {
            guard item.elements(forName: "category").contains(where: { $0.stringValue == "cli" }),
                  let title = item.elements(forName: "title").first?.stringValue,
                  title.hasPrefix(titlePrefix),
                  let html = item.elements(forLocalName: "encoded", uri: contentNamespace).first?.stringValue
            else { continue }

            let version = String(title.dropFirst(titlePrefix.count))
            guard version.range(of: #"\Av[0-9]{4}\.[0-9]{2}\.[0-9]{2}\z"#, options: .regularExpression) != nil,
                  !versions.contains(version)
            else { continue }

            let date = ReleaseDate.parseWithPrecision(item.elements(forName: "pubDate").first?.stringValue)?
                .date.ISO8601Format(.iso8601.year().month().day().dateSeparator(.dash))
            if let entry = AppcastHTMLChangelogParser.entry(
                html: html, version: version, date: date, preserveSingleHeading: true
            ) {
                entries.append(entry)
                versions.insert(version)
            }
        }
        return entries.isEmpty ? nil : Changelog(entries: entries.sorted { $0.version > $1.version })
    }
}
