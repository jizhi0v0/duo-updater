import Foundation

enum org_m0k_transmission {
    static let bundleID = "org.m0k.transmission"
    private static let httpsFeed = URL(string: "https://update.transmissionbt.com/appcast.xml")!
    private static let canonicalFeed = URL(string: "https://transmissionbt.com/appcast.xml")!
    private static let releaseAPI = URL(
        string: "https://api.github.com/repos/transmission/transmission/releases?per_page=40")!

    static let set = AppRecipeSet(
        family: "org-m0k-transmission",
        changelogs: [
            // History: docs/app-audits/org-m0k-transmission.md#历史与实测
            // The Sparkle highlights page links to these full release bodies.
            // The original notes group changes by affected platform and client.
            ChangelogRecipe(
                bundleID: bundleID, source: releaseAPI, mode: .json, channel: .stable,
                structuredFormat: .gitHubReleases,
                tagPattern: #"^([0-9]+(?:\.[0-9]+)+)$"#),
            // Published beta bundles use the same appcast and can graduate
            // to stable. Keep both histories for those installed copies.
            ChangelogRecipe(
                bundleID: bundleID, source: releaseAPI, mode: .json, channel: .beta,
                includesPromotedStable: true, structuredFormat: .gitHubReleases,
                tagPattern: #"^([0-9]+(?:\.[0-9]+)+(?:-beta\.[0-9]+)?)$"#),
        ],
        supersededFeeds: [
            bundleID: SparkleFeedCatalog.SupersededFeed(
                declared: URL(string: "http://update.transmissionbt.com/appcast.xml")!,
                live: httpsFeed,
                justification: .declaredFeedUsesHTTP),
        ])

    static func matchesFeed(bundleID: String?, feed: URL) -> Bool {
        bundleID?.lowercased() == self.bundleID && (feed == httpsFeed || feed == canonicalFeed)
    }

    static func isBeta(_ item: SparkleAppcastItem) -> Bool {
        if item.shortVersionString?.contains("-beta.") == true { return true }
        // Current vendor builds encode patch and beta in component 3. The
        // historical 14714.x archives precede that encoding and include finals.
        guard let build = item.version?.split(separator: "."),
              build.count == 3, let major = Int(build[0]), major >= 14718,
              let revision = Int(build[2]) else { return false }
        return revision % 100 != 99
    }

    static func resolve(
        installedVersion: String? = nil, readPreference: () throws -> Bool
    ) rethrows -> ResolvedChannel {
        // The toggle's handler was a no-op from 3.00 through 4.0.5. The
        // 2.x updater supported the preference through Sparkle's old tags.
        if let installedVersion, VersionComparator.isNewer("4.0.6", than: installedVersion) {
            let installedChannel = ReleaseChannel.detect(
                name: "Transmission", bundleID: bundleID, keystoneChannel: nil, version: installedVersion)
            if installedChannel == .beta || !VersionComparator.isNewer("3.00", than: installedVersion) {
                return ResolvedChannel(channel: installedChannel)
            }
        }
        return ResolvedChannel(channel: try readPreference() ? .beta : .stable)
    }

    static func resolveCurrent(installedVersion: String?) -> ResolvedChannel {
        do {
            return try resolve(installedVersion: installedVersion) {
                let domain = bundleID as CFString
                guard CFPreferencesAppSynchronize(domain) else {
                    throw CocoaError(.fileReadUnknown)
                }
                let value = CFPreferencesCopyAppValue("AutoUpdateBeta" as CFString, domain)
                if let number = value as? NSNumber { return number.boolValue }
                if let text = value as? NSString { return text.boolValue }
                return false
            }
        } catch {
            return ResolvedChannel(channel: .undetermined)
        }
    }
}
