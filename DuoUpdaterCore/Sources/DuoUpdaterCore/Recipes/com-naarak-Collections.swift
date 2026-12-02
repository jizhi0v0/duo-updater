import AppKit

enum com_naarak_Collections {
    static let set = AppRecipeSet(
        family: "com-naarak-Collections",
        changelogs: [
            // History: docs/app-audits/com-naarak-Collections.md#历史与实测
            // The direct edition's What's New page renders this document with JavaScript.
            ChangelogRecipe(
                bundleID: "com.naarak.Collections",
                source: URL(string: "https://naarakstudio.com/download/icollections/englishNews.rtf")!,
                structuredFormat: .iCollectionsRTF),
        ])

    static func notes(from body: String, maxEntries: Int?) -> Changelog? {
        // Import plain RTF from memory, with no document-type inference or resource URL.
        guard body.hasPrefix(#"{\rtf1"#), body.utf8.count <= 1_048_576,
              let text = NSAttributedString(rtf: Data(body.utf8), documentAttributes: nil)?.string
        else { return nil }
        let heading = /^What[’']s new in v\.([0-9]+(?:\.[0-9]+)+)(?:[: ].*)?$/
        var entries: [Changelog.Entry] = []
        var version: String?
        var items: [String] = []
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if let match = line.wholeMatch(of: heading) {
                if let version, !items.isEmpty {
                    entries.append(.init(version: version, date: nil, items: items))
                    if let maxEntries, entries.count >= maxEntries { break }
                }
                version = String(match.1)
                items = []
            } else if version != nil {
                // The current document uses both literal and RTF-generated list bullets.
                let item = line.trimmingCharacters(in: CharacterSet(charactersIn: "•").union(.whitespaces))
                if !item.isEmpty { items.append(item) }
            }
        }
        if let version, !items.isEmpty, entries.count < (maxEntries ?? Int.max) {
            entries.append(.init(version: version, date: nil, items: items))
        }
        return entries.isEmpty ? nil : Changelog(entries: entries)
    }
}
