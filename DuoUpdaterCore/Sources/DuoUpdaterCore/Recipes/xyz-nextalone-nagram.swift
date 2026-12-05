import Foundation

enum xyz_nextalone_nagram {
    private static let currentBundleID = "xyz.nextalone.nagram"
    private static let legacyBundleID = "xyz.nextalone.nagram.macos"
    private static let version = #"[0-9]+\.[0-9]+\.[0-9]+"#
    private static let testSuffix = #"-test\.[0-9]+$"#
    private static let versionPattern = #"^v(\#(version))-[0-9]+"# + testSuffix
    static let orderedTagPattern = #"^v(\#(version)-[0-9]+)"# + testSuffix

    static func matchesBundleID(_ id: String?) -> Bool {
        id == currentBundleID || id == legacyBundleID
    }

    static func usesTelegramAppcast(_ app: InstalledApp, feedURL: URL) -> Bool {
        matchesBundleID(app.bundleID) && feedURL.host?.lowercased() == "mac-updates.telegram.org"
    }

    static func build(forTag tag: String) -> String? {
        VendorProbeRecipe.extractVersion(
            from: tag, pattern: #"^v\#(version)-([0-9]+)"# + testSuffix)
    }

    static func hasDirectArchive(_ release: GitHubReleasesSource.Release, for rule: GitHubReleaseRule) -> Bool {
        guard let versionAndBuild = VendorProbeRecipe.extractVersion(
            from: release.tag, pattern: orderedTagPattern)
        else { return false }

        let prefix = rule.bundleID == legacyBundleID ? "Nagram-Native" : "Nagram"
        let filename = #"^\#(prefix)-\#(NSRegularExpression.escapedPattern(for: versionAndBuild))-[0-9a-f]+\.(?:zip|dmg)$"#
        let releaseURL = "https://github.com/\(rule.slug)/releases/download/\(release.tag)/"
        return release.assets.contains { asset in
            asset.name.range(of: filename, options: .regularExpression) != nil
                && asset.url.absoluteString == releaseURL + asset.name
        }
    }

    // History: docs/app-audits/xyz-nextalone-nagram.md#历史与实测
    // The old ID's last build is a separate app. Each direct copy follows only
    // the archives named for its bundle ID. The vendor's previews require manual installation.
    static let set = AppRecipeSet(
        family: "xyz-nextalone-nagram",
        githubRules: [
            GitHubReleaseRule(
                bundleID: currentBundleID, owner: "NextAlone", repo: "Nagram-macOS",
                usePrereleases: true, versionPattern: versionPattern, candidateScope: .highestVersion),
            GitHubReleaseRule(
                bundleID: legacyBundleID, owner: "NextAlone", repo: "Nagram-macOS",
                usePrereleases: true, versionPattern: versionPattern, candidateScope: .highestVersion,
                variant: "legacy"),
        ])
}
