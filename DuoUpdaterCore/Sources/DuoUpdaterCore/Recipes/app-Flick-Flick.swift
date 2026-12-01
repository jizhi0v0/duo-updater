import Foundation

enum app_Flick_Flick {
    private static let bundleID = "app.Flick.Flick"
    private static let stableTag = #"^v([0-9]+\.[0-9]+\.[0-9]+)$"#

    static let set = AppRecipeSet(
        family: "app-Flick-Flick",
        changelogs: [
            ChangelogRecipe(
                bundleID: bundleID,
                source: URL(string: "https://api.github.com/repos/MohtashamMurshid/flick/releases?per_page=40")!,
                mode: .json,
                structuredFormat: .gitHubReleases,
                tagPattern: stableTag),
        ],
        githubRules: [
            GitHubReleaseRule(
                bundleID: bundleID,
                owner: "MohtashamMurshid", repo: "flick",
                versionPattern: stableTag,
                installAssetPattern: #"^Flick-macOS-arm64\.dmg$"#,
                installerKind: .dmg,
                installTrust: .publishedDigestOnly),
        ])
}
