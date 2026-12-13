import Foundation

enum studio_nazaroff_thrum {
    // History: docs/app-audits/studio-nazaroff-thrum.md#历史与实测
    static let set = AppRecipeSet(
        family: "studio-nazaroff-thrum",
        githubRules: [
            GitHubReleaseRule(
                bundleID: "studio.nazaroff.thrum",
                owner: "aonetimeusername", repo: "thrum",
                versionPattern: #"^v([0-9]+(?:\.[0-9]+){2})$"#,
                installAssetPattern: #"^Thrum\.dmg$"#,
                installerKind: .dmg),
        ])
}
