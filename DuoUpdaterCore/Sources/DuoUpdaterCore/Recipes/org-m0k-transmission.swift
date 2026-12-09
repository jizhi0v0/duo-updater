import Foundation

enum org_m0k_transmission {
    private static let bundleID = "org.m0k.transmission"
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
                live: URL(string: "https://update.transmissionbt.com/appcast.xml")!,
                justification: .declaredFeedUsesHTTP),
        ])
}
