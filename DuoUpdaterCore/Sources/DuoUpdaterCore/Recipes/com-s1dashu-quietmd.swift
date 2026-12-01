import Foundation

enum com_s1dashu_quietmd {
    private static let bundleID = "com.s1dashu.quietmd"
    private static let stableTag = #"^v([0-9]+(?:\.[0-9]+)+)$"#

    static let set = AppRecipeSet(
        family: "com-s1dashu-quietmd",
        changelogs: [
            ChangelogRecipe(
                bundleID: bundleID,
                source: URL(string: "https://api.github.com/repos/s1dashu/quiet-md/releases?per_page=40")!,
                mode: .json,
                structuredFormat: .gitHubReleases,
                skipSections: ["English", "Packages / 安装包", "Validation"],
                tagPattern: stableTag),
        ],
        githubRules: [
            // The official updater uses the ZIP. The product rename kept the bundle ID
            // and the ZIP's internal name for compatibility with earlier updaters.
            // History: docs/app-audits/com-s1dashu-quietmd.md#历史与实测
            GitHubReleaseRule(
                bundleID: bundleID,
                owner: "s1dashu", repo: "quiet-md",
                versionPattern: stableTag,
                installAssetPattern: #"^quiet-md-[0-9]+(?:\.[0-9]+)+-macos-arm64\.zip$"#,
                installerKind: .zip),
        ])
}
