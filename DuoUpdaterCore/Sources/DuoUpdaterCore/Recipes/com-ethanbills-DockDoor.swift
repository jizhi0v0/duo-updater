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
        changelogPages: [bundleID: releasePage])

    /// DockDoor defaults to untagged releases and allows the shared feed's
    /// beta tag after an explicit opt-in in Settings.
    static func resolve(preference: String?) -> ResolvedChannel {
        ResolvedChannel(channel: preference == "beta" ? .beta : .stable)
    }

    static func resolveCurrent() -> ResolvedChannel {
        let preferenceFile = FileManager.default.homeDirectoryForCurrentUser
            .appending(path: "Library/Preferences/\(bundleID).plist")
        do {
            if let data = try ChannelBinding.readSmallPreferenceFile(at: preferenceFile, limit: 262_144),
               try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] == nil {
                return ResolvedChannel(channel: .undetermined)
            }
        } catch {
            return ResolvedChannel(channel: .undetermined)
        }

        let domain = bundleID as CFString
        guard CFPreferencesAppSynchronize(domain) else {
            return ResolvedChannel(channel: .undetermined)
        }
        return resolve(preference: CFPreferencesCopyAppValue(channelKey as CFString, domain) as? String)
    }
}
