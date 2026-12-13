import Foundation

enum com_alexpo_typecue {
    // History: docs/app-audits/com-alexpo-typecue.md#历史与实测
    static let set = AppRecipeSet(
        family: "com-alexpo-typecue",
        githubRules: [
            GitHubReleaseRule(
                bundleID: "com.alexpo.typecue",
                owner: "alexpolonsky", repo: "TypeCue",
                versionPattern: #"^v([0-9]+(?:\.[0-9]+){2})$"#,
                installAssetPattern: #"^TypeCue\.dmg$"#,
                installerKind: .dmg),
        ])
}
