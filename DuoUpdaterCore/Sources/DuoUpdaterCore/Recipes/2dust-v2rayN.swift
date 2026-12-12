import Foundation

enum _2dust_v2rayN {
    static let bundleID = "2dust.v2rayN"
    private static let tag = #"^([0-9]+(?:\.[0-9]+){2})$"#
    private static let history = URL(string: "https://api.github.com/repos/2dust/v2rayN/releases?per_page=40")!

    // The GUI and the individual proxy cores have separate prerelease choices.
    // The DMG ships NotStoreConfigHere.txt, so .NET uses Application Support.
    static var settingsURL: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(
            "Library/Application Support/v2rayN/guiConfigs/guiNConfig.json")
    }

    static func resolveChannel(at url: URL = settingsURL) -> ResolvedChannel? {
        struct Settings: Decodable {
            struct Update: Decodable {
                let CheckPreReleaseCoreTypes: [String]?
                let CheckPreReleaseUpdate: Bool?
            }
            let CheckUpdateItem: Update?
        }
        do {
            guard let data = try ChannelBinding.readSmallPreferenceFile(at: url, limit: 1 << 20),
                  let update = try JSONDecoder().decode(Settings.self, from: data).CheckUpdateItem,
                  let preview = update.CheckPreReleaseCoreTypes?.contains("v2rayN")
                    ?? update.CheckPreReleaseUpdate else { return nil }
            return ResolvedChannel(channel: preview ? .beta : .stable)
        } catch {
            // An unreadable preference may have explicitly opted out of previews.
            return ResolvedChannel(channel: .undetermined)
        }
    }

    static func diskImagePattern(for arch: HostArch) -> String {
        arch == .arm64 ? #"^v2rayN-macos-arm64\.dmg$"# : #"^v2rayN-macos-64\.dmg$"#
    }

    // The signed resource seal is incomplete in both tracks. Neither track
    // can use the Developer ID or published-digest install route.

    // History: docs/app-audits/2dust-v2rayN.md#历史与实测
    static let set = AppRecipeSet(
        family: "2dust-v2rayN",
        changelogs: [
            ChangelogRecipe(
                bundleID: bundleID, source: history, mode: .json,
                maxEntries: 20, channel: .stable, structuredFormat: .gitHubReleases,
                tagPattern: tag),
            ChangelogRecipe(
                bundleID: bundleID, source: history, mode: .json,
                maxEntries: 40, channel: .beta, includesPromotedStable: true,
                structuredFormat: .gitHubReleases, tagPattern: tag),
        ],
        githubRules: [
            GitHubReleaseRule(
                bundleID: bundleID, owner: "2dust", repo: "v2rayN",
                versionPattern: tag, candidateScope: .highestVersion),
            GitHubReleaseRule(
                bundleID: bundleID, owner: "2dust", repo: "v2rayN",
                usePrereleases: true, versionPattern: tag,
                candidateScope: .highestVersion, installedTagPrefix: "",
                channel: .beta),
        ])
}
