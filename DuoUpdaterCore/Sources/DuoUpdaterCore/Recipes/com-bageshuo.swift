import Foundation

enum com_bageshuo {
    private static let bundleID = "com.bageshuo"

    static let set = AppRecipeSet(
        family: "com-bageshuo",
        probes: [
            // History: docs/app-audits/com-bageshuo.md#历史与实测
            // The direct Mac updater publishes its marketing version and a
            // complete universal archive under the Apple Silicon target.
            VendorProbeRecipe(
                bundleID: bundleID,
                url: URL(string: "https://codown.youdao.com/bageshuo/latest.json")!,
                mode: .responseBody,
                versionPattern: #""version"\s*:\s*"([0-9]+\.[0-9]+\.[0-9]+)""#,
                downloadURL: URL(string: "https://bug.youdao.com/")!,
                changelogURL: URL(string: "https://bug.youdao.com/#/changelog")!,
                install: VendorInstallSpec(
                    urlSource: .bodyPattern(
                        #""darwin-aarch64"\s*:\s*\{[^{}]*"url"\s*:\s*"(https://codown\.youdao\.com/bageshuo/releases/[^"/]+/[^"/]+\.app\.tar\.gz)""#),
                    kind: .tarGz))
        ],
        changelogs: [
            ChangelogRecipe(
                bundleID: bundleID,
                source: URL(string: "https://iau-json-store.youdao.com/api/v1/runtime/projects/bageshuo/items?key=changelog")!,
                mode: .json,
                structuredFormat: .bageshuoChangelog)
        ])

    private struct ChangelogResponse: Decodable {
        struct Payload: Decodable {
            struct Platforms: Decodable {
                let mac: [Row]
            }
            let platforms: Platforms
        }
        let data: Payload
    }

    // The public list also contains drafts. Decode each row independently
    // so an incomplete draft cannot suppress published releases.
    private struct Row: Decodable {
        let release: Release?

        init(from decoder: Decoder) {
            release = try? Release(from: decoder)
        }
    }

    private struct Release: Decodable {
        struct Section: Decodable {
            let title: String?
            let items: [String]?
        }
        let version: String
        let date: String?
        let visible: Bool
        let status: String?
        let title: String
        let summary: String?
        let changes: [String]?
        let sections: [Section]?

        var entry: Changelog.Entry? {
            let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty else { return nil }
            let summaryNotes = [summary].compactMap { $0 }.filter { !$0.isEmpty }
            let sections = sections ?? []
            let changes = changes ?? []
            let items = summaryNotes + sections.flatMap { $0.items ?? [] } + changes
            var content = summaryNotes.map(Changelog.Entry.Block.note)
            for section in sections {
                guard let notes = section.items, !notes.isEmpty else { continue }
                if let heading = section.title, !heading.isEmpty { content.append(.heading(heading)) }
                content += notes.map(Changelog.Entry.Block.note)
            }
            content += changes.map(Changelog.Entry.Block.note)
            return .init(title: title, version: version, date: date.flatMap { $0.isEmpty ? nil : $0 },
                         items: items, content: sections.isEmpty ? [] : content)
        }
    }

    static func decodeChangelog(_ body: String, maxEntries: Int?) -> Changelog? {
        guard let response = try? JSONDecoder().decode(ChangelogResponse.self, from: Data(body.utf8)) else {
            return nil
        }
        let entries = response.data.platforms.mac.compactMap(\.release).filter {
            $0.visible && $0.status != "testing"
        }.sorted {
            let leftDate = $0.date ?? ""
            let rightDate = $1.date ?? ""
            if leftDate != rightDate { return leftDate > rightDate }
            return VersionComparator.isNewer($0.version, than: $1.version)
        }.compactMap(\.entry)
        return entries.isEmpty ? nil : Changelog(entries: Array(entries.prefix(maxEntries ?? entries.count)))
    }
}
