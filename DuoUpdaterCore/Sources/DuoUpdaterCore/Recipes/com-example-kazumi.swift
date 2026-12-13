import Foundation

enum com_example_kazumi {
    private static let bundleID = "com.example.kazumi"
    private static let stableTag = #"^([0-9]+(?:\.[0-9]+)+)$"#

    // History: docs/app-audits/com-example-kazumi.md#历史与实测
    // The universal DMG carries an ad-hoc signed app without a Team ID.
    // Only the GitHub asset digest can authorize this download.
    static let set = AppRecipeSet(
        family: "com-example-kazumi",
        changelogs: [
            ChangelogRecipe(
                bundleID: bundleID,
                source: URL(string: "https://api.github.com/repos/Predidit/Kazumi/releases?per_page=40")!,
                mode: .json, structuredFormat: .gitHubReleases,
                tagPattern: stableTag),
        ],
        githubRules: [
            GitHubReleaseRule(
                bundleID: bundleID, owner: "Predidit", repo: "Kazumi",
                versionPattern: stableTag,
                installAssetPattern: #"^Kazumi_macos_[0-9]+(?:\.[0-9]+)+\.dmg$"#,
                installerKind: .dmg, installTrust: .publishedDigestOnly),
        ])
}
