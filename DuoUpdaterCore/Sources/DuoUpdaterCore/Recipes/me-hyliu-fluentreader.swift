import Foundation

enum me_hyliu_fluentreader {
    static let bundleID = "me.hyliu.fluentreader"
    private static let stableTag = #"^v([0-9]+(?:\.[0-9]+)+)$"#

    // History: docs/app-audits/me-hyliu-fluentreader.md#历史与实测
    // The App Store build has its own bundle ID. The direct build uses
    // a universal disk image. The unpacked ZIP is for Windows.
    static let set = AppRecipeSet(
        family: "me-hyliu-fluentreader",
        changelogs: [
            ChangelogRecipe(
                bundleID: bundleID,
                source: URL(string: "https://api.github.com/repos/yang991178/fluent-reader/releases?per_page=40")!,
                mode: .json, structuredFormat: .gitHubReleases,
                tagPattern: stableTag),
        ],
        githubRules: [
            GitHubReleaseRule(
                bundleID: bundleID, owner: "yang991178", repo: "fluent-reader",
                versionPattern: stableTag, candidateScope: .highestVersion,
                installAssetPattern: #"^Fluent\.Reader\.[0-9]+(?:\.[0-9]+)+\.dmg$"#,
                installerKind: .dmg),
        ])
}
