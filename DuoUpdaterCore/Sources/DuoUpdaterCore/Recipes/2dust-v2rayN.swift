import Foundation

enum _2dust_v2rayN {
    static let bundleID = "2dust.v2rayN"
    private static let tag = #"^([0-9]+(?:\.[0-9]+){2})$"#
    private static let history = URL(string: "https://api.github.com/repos/2dust/v2rayN/releases?per_page=40")!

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
                versionPattern: tag),
            GitHubReleaseRule(
                bundleID: bundleID, owner: "2dust", repo: "v2rayN",
                usePrereleases: true, versionPattern: tag,
                installedTagPrefix: "",
                channel: .beta),
        ],
        githubChannelProofs: [
            // A preview follows the next release, including a stable graduation.
            ChannelProofKey(bundleID, .beta): .recipeAnchor(#"^true$"#, in: ["usePrereleases"]),
        ])
}
