import Foundation

enum studio_nazaroff_timbre {
    // History: docs/app-audits/studio-nazaroff-timbre.md#历史与实测
    static let set = AppRecipeSet(
        family: "studio-nazaroff-timbre",
        githubRules: [
            GitHubReleaseRule(
                bundleID: "studio.nazaroff.timbre",
                owner: "aonetimeusername", repo: "timbre",
                versionPattern: #"^v([0-9]+(?:\.[0-9]+){2})$"#,
                installAssetPattern: #"^Timbre-[0-9]+(?:\.[0-9]+){2}\.dmg$"#,
                installerKind: .dmg),
        ])
}
