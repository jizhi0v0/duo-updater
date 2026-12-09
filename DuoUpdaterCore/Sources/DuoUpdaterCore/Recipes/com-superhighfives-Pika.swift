import Foundation

enum com_superhighfives_Pika {
    static let bundleID = "com.superhighfives.Pika"
    static let stableFeed = URL(string: "https://superhighfives.com/releases/pika")!
    static let betaFeed = URL(string: "https://superhighfives.com/releases/pika/betas")!

    static func resolve(
        betaUpdates: Any?, declaredFeed: URL? = nil, hasSparklePublicKey: Bool = true,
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
        guard let value = betaUpdates as? NSNumber,
              CFGetTypeID(value) == CFBooleanGetTypeID(), value.boolValue else { return stable }
        return ResolvedChannel(channel: .beta, feedOverride: betaFeed)
    }

    static func resolveCurrent(
        declaredFeed: URL?, hasSparklePublicKey: Bool, installedVersion: String?
    ) -> ResolvedChannel? {
        CFPreferencesAppSynchronize(bundleID as CFString)
        let preference = CFPreferencesCopyAppValue("betaUpdates" as CFString, bundleID as CFString)
        return resolve(betaUpdates: preference, declaredFeed: declaredFeed,
                       hasSparklePublicKey: hasSparklePublicKey, installedVersion: installedVersion)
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
