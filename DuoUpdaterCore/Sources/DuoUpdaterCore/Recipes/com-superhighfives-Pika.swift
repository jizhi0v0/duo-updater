import Foundation

enum com_superhighfives_Pika {
    static let bundleID = "com.superhighfives.Pika"
    static let stableFeed = URL(string: "https://superhighfives.com/releases/pika")!
    static let betaFeed = URL(string: "https://superhighfives.com/releases/pika/betas")!

    static func resolve(
        betaUpdates: @autoclosure () -> Bool?, declaredFeed: URL? = nil, hasSparklePublicKey: Bool = true,
        installedVersion: String? = nil
    ) -> ResolvedChannel? {
        // The App Store target shares the bundle ID and ships without this key.
        // Older direct copies have the key even when the delegate sets all feed URLs.
        guard hasSparklePublicKey, declaredFeed == nil || declaredFeed == stableFeed else { return nil }
        let stable = ResolvedChannel(channel: .stable, feedOverride: stableFeed)
        // Direct builds through 0.0.7 always requested the stable feed.
        if let installedVersion,
           VersionComparator.compare(installedVersion, "0.0.8-beta1") == .orderedAscending {
            return stable
        }
        guard let betaUpdates = betaUpdates() else { return ResolvedChannel(channel: .undetermined) }
        return betaUpdates ? ResolvedChannel(channel: .beta, feedOverride: betaFeed) : stable
    }

    static func resolveBundle(
        feeds: [String: URL], strings: [String: String], bundleURL: URL?, betaUpdates: @autoclosure () -> Bool?
    ) -> ResolvedChannel? {
        let hasBundle = bundleURL != nil || !strings.isEmpty
        return resolve(betaUpdates: betaUpdates(), declaredFeed: feeds["SUFeedURL"],
                       hasSparklePublicKey: !hasBundle || strings["SUPublicEDKey"]?.isEmpty == false,
                       installedVersion: strings["CFBundleShortVersionString"])
    }

    static func betaPreference() -> Bool? {
        let domain = bundleID as CFString
        guard CFPreferencesAppSynchronize(domain) else { return nil }
        // Defaults 4.2.2 reads object(forKey:) as? Bool and defaults to false.
        return CFPreferencesCopyAppValue("betaUpdates" as CFString, domain) as? Bool ?? false
    }

    // History: docs/app-audits/com-superhighfives-Pika.md#历史与实测
    // Each appcast item mirrors its GitHub release notes as HTML. The Beta
    // appcast carries prereleases together with their subsequent stable releases.
    private static func notes(channel: ReleaseChannel, feed: URL) -> ChangelogRecipe {
        let version = channel == .beta ? #"[0-9]+(?:\.[0-9]+){2}(?:-beta[0-9]+)?"# : #"[0-9]+(?:\.[0-9]+){2}"#
        return ChangelogRecipe(
            bundleID: bundleID,
            source: feed,
            entryPattern: #"<item>\s*<title>v(?<version>\#(version))\s+-\s+[^<]+</title>"#
                + #"\s*<description>\s*<!\[CDATA\[(?<body>(?:(?!\]\]>).)*)\]\]>\s*</description>\s*<pubDate>(?<date>[^<]+)</pubDate>"#,
            itemPatterns: [#"<(p|li)\b[^>]*>(?<item>.*?)</\1>"#],
            channel: channel,
            headingPattern: #"<h3\b[^>]*>(?<heading>.*?)</h3>"#)
    }

    static let set = AppRecipeSet(
        family: "com-superhighfives-Pika",
        changelogs: [notes(channel: .stable, feed: stableFeed), notes(channel: .beta, feed: betaFeed)],
        bindingProofs: [
            ChannelProofKey(bundleID, .beta):
                .recipeAnchor(#"^https://superhighfives\.com/releases/pika/betas$"#, in: ["feedOverride"]),
        ])
}
