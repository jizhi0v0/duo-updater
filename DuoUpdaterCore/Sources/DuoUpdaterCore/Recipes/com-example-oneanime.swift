import Foundation

enum com_example_oneanime {
    private static let bundleID = "com.example.oneanime"
    private static let stableTag = #"^([0-9]+(?:\.[0-9]+)+)$"#

    // History: docs/app-audits/com-example-oneanime.md#历史与实测
    // The universal DMG carries an ad-hoc signed app without a Team ID.
    // Only the GitHub asset digest can authorize this download.
    static let set = AppRecipeSet(
        family: "com-example-oneanime",
        changelogs: [
            ChangelogRecipe(
                bundleID: bundleID,
                source: URL(string: "https://api.github.com/repos/Predidit/oneAnime/releases?per_page=40")!,
                mode: .json, structuredFormat: .gitHubReleases,
                tagPattern: stableTag),
        ],
        githubRules: [
            GitHubReleaseRule(
                bundleID: bundleID, owner: "Predidit", repo: "oneAnime",
                versionPattern: stableTag,
                installAssetPattern: #"^oneAnime_macos_[0-9]+(?:\.[0-9]+)+\.dmg$"#,
                installerKind: .dmg, installTrust: .publishedDigestOnly),
        ])
}
