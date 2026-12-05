import Foundation

enum dev_recordly_app {
    static let bundleID = "dev.recordly.app"
    private static let stableTag = #"^v([0-9]+(?:\.[0-9]+)+)$"#
    private static let experimentalTag = #"^v([0-9]+(?:\.[0-9]+)+(?:-beta\.[0-9]+)?)$"#
    private static let armDMG = #"^Recordly-arm64\.dmg$"#

    // History: docs/app-audits/dev-recordly-app.md#历史与实测
    static let set = AppRecipeSet(
        family: "dev-recordly-app",
        githubRules: [
            GitHubReleaseRule(
                bundleID: bundleID, owner: "webadderallorg", repo: "Recordly",
                versionPattern: stableTag, installAssetPattern: armDMG, installerKind: .dmg),
            GitHubReleaseRule(
                bundleID: bundleID, owner: "webadderallorg", repo: "Recordly",
                usePrereleases: true, versionPattern: experimentalTag,
                candidateScope: .highestVersion, installAssetPattern: armDMG,
                installerKind: .dmg, channel: .beta),
        ],
        githubChannelProofs: [
            // Experimental builds and their stable promotions share the asset name.
            ChannelProofKey(bundleID, .beta): .recipeAnchor(
                #"^true$|beta\\\.|^highestVersion$"#,
                in: ["usePrereleases", "versionPattern", "candidateScope"]),
        ])
}
