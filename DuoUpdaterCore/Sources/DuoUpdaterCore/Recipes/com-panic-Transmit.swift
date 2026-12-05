import Foundation

enum com_panic_Transmit {
    static let bundleID = "com.panic.Transmit"
    private static let declaredFeed = URL(string: "https://www.panic.com/updates/update.php")!
    static let stableFeed = URL(string: "https://www.panic.com/updates/update.php?appName=Transmit%205&appVersion=5")!
    private static let stableVersion = #"5(?:\.[0-9]+)+"#

    static func replacement(for feed: URL?, installedVersion: String?) -> URL? {
        // Panic uses the same bare URL for several paid generations. Only the
        // stable 5.x bundles use these product parameters.
        guard feed == declaredFeed, isStableVersion(installedVersion) else { return nil }
        return stableFeed
    }

    static func matchesFeed(bundleID: String?, feedURL: URL) -> Bool {
        bundleID?.lowercased() == Self.bundleID.lowercased() && feedURL == stableFeed
    }

    static func isStableVersion(_ version: String?) -> Bool {
        version?.range(of: #"\A\#(stableVersion)\z"#, options: .regularExpression) != nil
    }

    // History: docs/app-audits/com-panic-Transmit.md#历史与实测
    static let set = AppRecipeSet(
        family: "com-panic-Transmit",
        changelogs: [
            ChangelogRecipe(
                bundleID: bundleID,
                source: stableFeed,
                entryPattern: #"<h2\b[^>]*>(?<version>\#(stableVersion))</h2>\s*(?:<ul>\s*<li>(?<date>[A-Z][a-z]+ [0-9]{1,2}(?:st|nd|rd|th)?, [0-9]{4})</li>\s*</ul>\s*)?(?<body>.*?)</article>"#,
                itemPatterns: [#"<li\b[^>]*>(?<item>.*?)(?=<li\b|<ul\b|</li>)"#],
                headingPattern: #"<h[34]\b[^>]*>(?<heading>.*?)</h[34]>"#,
                feedPagePattern: #"^https://help\.panic\.com/{1,2}releasenotes/transmit5/$"#),
        ],
        oneClickGates: [
            // 5.6 removed Transmit Disk. Keep the 5.x update visible and ask
            // users of those older releases to choose the migration themselves.
            OneClickGate(
                bundleID: bundleID,
                requirement: .installedVersion(pattern: #"\A5\.(?:[6-9]|[1-9][0-9]+)(?:\.[0-9]+)*\z"#),
                reason: "Panic removed Transmit Disk in Transmit 5.6. Review Panic's migration instructions before updating"),
        ])
}
