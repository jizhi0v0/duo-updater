import Foundation

enum com_eslamfaisal_opengittree {
    static let bundleID = "com.eslamfaisal.opengittree"
    private static let stableTag = #"^v([0-9]+\.[0-9]+\.[0-9]+)$"#

    // History: docs/app-audits/com-eslamfaisal-opengittree.md#历史与实测
    // Git Tree publishes a versioned universal DMG, a fixed-name copy
    // and an in-app update archive. Pin both the offer and notes to the DMG.
    static let set = AppRecipeSet(
        family: "com-eslamfaisal-opengittree",
        changelogs: [
            ChangelogRecipe(
                bundleID: bundleID,
                source: URL(string: "https://api.github.com/repos/git-tree-app/gittree/releases?per_page=40")!,
                mode: .json, structuredFormat: .gitHubReleases,
                skipSections: ["Download", "Downloads", "Install", "First launch", "Verify the download"],
                tagPattern: stableTag),
        ],
        githubRules: [
            GitHubReleaseRule(
                bundleID: bundleID, owner: "git-tree-app", repo: "gittree", listPageSize: 40,
                versionPattern: stableTag, candidateScope: .highestVersion,
                installAssetPattern: #"^Git-Tree_[0-9]+\.[0-9]+\.[0-9]+_universal\.dmg$"#,
                installerKind: .dmg),
        ])
}
