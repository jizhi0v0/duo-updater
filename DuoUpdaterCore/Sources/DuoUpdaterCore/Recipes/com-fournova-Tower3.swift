import Foundation

enum com_fournova_Tower3 {
    static let bundleID = "com.fournova.Tower3"
    static let stableFeed = URL(string: "https://updates.fournova.com/updates/tower3-mac/stable")!
    static let betaFeed = URL(string: "https://updates.fournova.com/updates/tower3-mac/beta")!

    static func resolve(preference: Any?) -> ResolvedChannel {
        switch preference == nil ? "stable" : preference as? String {
        case "stable":
            return ResolvedChannel(channel: .stable, feedOverride: stableFeed)
        case "beta":
            return ResolvedChannel(channel: .beta, feedOverride: betaFeed)
        default:
            // Access-token channels are configured only inside Tower.
            return ResolvedChannel(channel: .undetermined)
        }
    }

    static func resolveCurrent(declaredFeed: String?, hasBundle: Bool) -> ResolvedChannel? {
        // The updater supplies this placeholder's feed at runtime. Leave any
        // new bundle's real declaration in place.
        guard !hasBundle || declaredFeed == "NULL" else { return nil }
        CFPreferencesAppSynchronize(bundleID as CFString)
        let value = CFPreferencesCopyAppValue("GTUserDefaultsUpdatesReleaseChannel" as CFString,
                                              bundleID as CFString)
        return resolve(preference: value)
    }

    // Tower's appcast holds the latest build only. The track's history lists
    // a separate set of notes for each build, including repeats of the same
    // marketing version on beta. Keep the build in the title to distinguish them.
    private static func changelog(track: String, channel: ReleaseChannel) -> ChangelogRecipe {
        ChangelogRecipe(
            bundleID: bundleID,
            source: URL(string: "https://www.git-tower.com/updates/tower3-mac/\(track)/releases")!,
            entryPattern: #"<h2>(?<title>(?<version>[0-9]+(?:\.[0-9]+)+) \([0-9]+\))</h2>\s*<ul class="list-group">(?<body>(?:(?!</ul>|<h2>)[\s\S])*)</ul>"#,
            itemPatterns: [#"<li>(?!\s*(?:#{1,6}[ \t]+|</li>))(?<item>(?:(?!</?li\b)[\s\S])+)</li>"#],
            markdownSource: true,
            channel: channel,
            excludedChannels: [.undetermined],
            headingPattern: #"<li>\s*#{1,6}[ \t]+(?<heading>[^<]+?)\s*</li>"#)
    }

    // History: docs/app-audits/com-fournova-Tower3.md#历史与实测
    static let set = AppRecipeSet(
        family: "com-fournova-Tower3",
        changelogs: [
            changelog(track: "stable", channel: .stable),
            changelog(track: "beta", channel: .beta),
        ],
        bindingProofs: [
            ChannelProofKey(bundleID, .beta):
                .recipeAnchor(#"^https://updates\.fournova\.com/updates/tower3-mac/beta$"#,
                              in: ["feedOverride"]),
        ])

    static func matchesFeed(bundleID: String?, feedURL: URL) -> Bool {
        bundleID?.caseInsensitiveCompare(Self.bundleID) == .orderedSame
            && (feedURL == stableFeed || feedURL == betaFeed)
    }
}
