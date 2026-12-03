import Foundation

enum net_tunnelblick_tunnelblick {
    static let bundleID = "net.tunnelblick.tunnelblick"
    private static let downloads = URL(string: "https://tunnelblick.net/downloads.html")!
    private static let notes = URL(string: "https://tunnelblick.net/cRlsNotes.html")!
    private static let publicFeed = "https://tunnelblick.net/appcast-v4.rss"
    private static let forcedPreferences = URL(fileURLWithPath:
        "/Library/Application Support/Tunnelblick/forced-preferences.plist")

    // History: docs/app-audits/net-tunnelblick-tunnelblick.md#历史与实测
    static let set = AppRecipeSet(
        family: "net-tunnelblick-tunnelblick",
        probes: [
            probe(beta: false),
            probe(beta: true),
        ],
        changelogs: [
            changelog(beta: false),
            changelog(beta: true),
        ])

    private static let enclosure = #"<enclosure\b(?=[^>]*\ssparkle:architectures="arm64")[^>]*"#
    private static let build = #"\ssparkle:version="([0-9]+)""#

    private static func probe(beta: Bool) -> VendorProbeRecipe {
        let suffix = beta ? "b" : "s"
        return VendorProbeRecipe(
            bundleID: bundleID,
            url: URL(string: "https://tunnelblick.net/appcast-v4-\(suffix).rss")!,
            mode: .responseBody,
            versionPattern: enclosure + build,
            downloadURL: downloads,
            changelogURL: notes,
            versionIsBuild: true,
            displayVersionPattern: enclosure + #"\ssparkle:shortVersionString="([^"<>]+)""#,
            publishedAtPattern: #"<pubDate>\s*([^<]+)</pubDate>"#,
            minimumSystemVersionPattern: #"\ssparkle:minimumSystemVersion="([0-9.]+)""#,
            maximumSystemVersionPattern: #"\ssparkle:maximumSystemVersion="([0-9.]+)""#,
            entryStartPattern: #"<item\b"#,
            channel: beta ? .beta : .stable)
    }

    private static func changelog(beta: Bool) -> ChangelogRecipe {
        let version = #"[0-9]+(?:\.[0-9]+)+"# + (beta ? #"beta[0-9]+"# : "")
        return ChangelogRecipe(
            bundleID: bundleID,
            source: notes,
            entryPattern: #"<p><strong>(?<version>\#(version)) build [0-9]+ \((?<date>[0-9-]+)\)[^<]*(?:<span\b[^>]*>[^<]*</span>)?</strong></p>(?<body>.*?)(?=<p><strong>[0-9]|<h[23]\b|</body>)"#,
            itemPatterns: [#"<li\b[^>]*>(?<item>.*?)</li>"#],
            channel: beta ? .beta : .stable)
    }

    static func resolve(declaredFeed: String?, version: String?, includeBetas: Bool,
                        hasCustomPreferences: Bool) -> ResolvedChannel {
        // Leave administratively managed, legacy and repackaged feeds to the
        // vendor. Its privileged installer also owns daemon and VPN migration.
        guard declaredFeed == publicFeed, !hasCustomPreferences else {
            return ResolvedChannel(channel: .undetermined, feedOverride: nil)
        }
        let beta = includeBetas || version?.contains("beta") == true
        return ResolvedChannel(channel: beta ? .beta : .stable, feedOverride: nil)
    }

    static func resolveCurrent(
        bundleStrings: [String: String], bundleURL: URL?, systemPreferences: URL = forcedPreferences
    ) -> ResolvedChannel {
        let deployedPreferences = bundleURL?.appendingPathComponent("Contents/Resources/Deploy/forced-preferences.plist")
        let system: [String: Any]
        let deployed: [String: Any]
        do {
            system = try preferences(at: systemPreferences)
            deployed = try deployedPreferences.map { try preferences(at: $0) } ?? [:]
        } catch {
            return ResolvedChannel(channel: .undetermined)
        }

        let user = UserDefaults(suiteName: bundleID)?.dictionaryRepresentation() ?? [:]
        let key = "updateCheckBetas"
        let beta = preference(key, in: system) ?? preference(key, in: deployed) ?? preference(key, in: user)
        let includeBetas = (beta as? NSNumber)?.boolValue ?? (beta as? NSString)?.boolValue ?? false
        return resolve(
            declaredFeed: bundleURL == nil && bundleStrings.isEmpty ? publicFeed : bundleStrings["SUFeedURL"],
            version: bundleStrings["CFBundleShortVersionString"],
            includeBetas: includeBetas,
            // The vendor's readOnlyStringForKey consults only system preferences.
            hasCustomPreferences: ["updateFeedURL", "SUFeedURL"].contains { system[$0] is String })
    }

    private static func preferences(at url: URL) throws -> [String: Any] {
        guard FileManager.default.fileExists(atPath: url.path) else { return [:] }
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard values.isRegularFile == true, let size = values.fileSize, size <= 1_048_576,
              let plist = try PropertyListSerialization.propertyList(
                  from: Data(contentsOf: url), format: nil) as? [String: Any] else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return plist
    }

    private static func preference(_ key: String, in preferences: [String: Any]) -> Any? {
        preferences[key] ?? preferences.first {
            $0.key.count > 1 && $0.key.hasPrefix("*") && key.hasSuffix($0.key.dropFirst())
        }?.value
    }
}
