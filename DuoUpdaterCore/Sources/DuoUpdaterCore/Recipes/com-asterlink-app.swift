import Foundation

enum com_asterlink_app {
    static let bundleID = "com.asterlink.app"
    private static let stableTag = #"^v([0-9]+(?:\.[0-9]+)+)\+[0-9]+$"#

    // History: docs/app-audits/com-asterlink-app.md#历史与实测
    // The upstream macOS download is marked test on every official tag.
    // The number after + is CFBundleVersion, not part of the short version.
    static let set = AppRecipeSet(
        family: "com-asterlink-app",
        changelogs: [
            ChangelogRecipe(
                bundleID: bundleID,
                source: URL(string: "https://api.github.com/repos/z7786/wenxi/releases?per_page=40")!,
                mode: .json, structuredFormat: .gitHubReleases,
                tagPattern: stableTag),
        ],
        githubRules: [
            GitHubReleaseRule(
                bundleID: bundleID, owner: "z7786", repo: "wenxi",
                versionPattern: stableTag, candidateScope: .highestVersion,
                installAssetPattern: #"^asterlink-[0-9]+(?:\.[0-9]+)+\+[0-9]+-macos-arm64-test\.dmg$"#,
                installerKind: .dmg, installTrust: .publishedDigestOnly),
        ])
}
