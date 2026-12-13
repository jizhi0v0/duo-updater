import Foundation

enum glass_kagerou_rilmazafone {
    // History: docs/app-audits/glass-kagerou-rilmazafone.md#历史与实测
    static let set = AppRecipeSet(
        family: "glass-kagerou-rilmazafone",
        githubRules: [
            GitHubReleaseRule(
                bundleID: "glass.kagerou.rilmazafone",
                owner: "kageroumado", repo: "rilmazafone",
                versionPattern: #"^v?([0-9]+(?:\.[0-9]+){1,2})$"#,
                installAssetPattern: #"^Rilmazafone-[0-9]+(?:\.[0-9]+){1,2}\.dmg$"#,
                installerKind: .dmg),
        ])
}
