import Foundation

enum com_ethanbills_DockDoor {
    static let bundleID = "com.ethanbills.DockDoor"
    private static let channelKey = "updateChannel"
    private static let releaseAPI = URL(
        string: "https://api.github.com/repos/ejbills/DockDoor/releases?per_page=40")!
    private static let releasePage = URL(string: "https://github.com/ejbills/DockDoor/releases")!

    static let set = AppRecipeSet(
        family: "com-ethanbills-DockDoor",
        changelogs: [
            // History: docs/app-audits/com-ethanbills-DockDoor.md#历史与实测
            // The stable appcast links to a single rolling web page. GitHub
            // carries versioned notes with the vendor's Markdown sections.
            ChangelogRecipe(
                bundleID: bundleID, source: releaseAPI, mode: .json, channel: .stable,
                structuredFormat: .gitHubReleases,
                tagPattern: #"^v?([0-9]+(?:\.[0-9]+)+)$"#),
            // Sparkle allows both beta-tagged and untagged releases after opt-in.
            ChangelogRecipe(
                bundleID: bundleID, source: releaseAPI, mode: .json, channel: .beta,
                includesPromotedStable: true, structuredFormat: .gitHubReleases,
                tagPattern: #"^v?([0-9]+(?:\.[0-9]+)+(?:b[0-9]+|[-_]pre_?[0-9]+(?:_[0-9]+)*)?)$"#),
        ],
        changelogPages: [bundleID.lowercased(): releasePage])

    /// The setting first shipped in 1.18.4.6-pre1_19. Older copies continue
    /// to use the untagged feed even if a newer copy saved the Beta preference.
    static func resolve(
        installedVersion: String? = nil, preference: () throws -> String?
    ) rethrows -> ResolvedChannel {
        if let installedVersion, VersionComparator.isNewer("1.18.4.6-pre1_19", than: installedVersion) {
            return ResolvedChannel(channel: .stable)
        }
        return ResolvedChannel(channel: try preference() == "beta" ? .beta : .stable)
    }

    static func resolveCurrent(installedVersion: String?) -> ResolvedChannel {
        do {
            return try resolve(installedVersion: installedVersion) {
                let domain = bundleID as CFString
                guard CFPreferencesAppSynchronize(domain) else {
                    throw CocoaError(.fileReadUnknown)
                }
                return CFPreferencesCopyAppValue(channelKey as CFString, domain) as? String
            }
        } catch {
            return ResolvedChannel(channel: .undetermined)
        }
    }
}
