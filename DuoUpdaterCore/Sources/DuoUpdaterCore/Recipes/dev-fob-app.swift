import Foundation

enum dev_fob_app {
    // History: docs/app-audits/dev-fob-app.md#历史与实测
    static let set = AppRecipeSet(
        family: "dev-fob-app",
        githubRules: [
            GitHubReleaseRule(
                bundleID: "dev.fob.app",
                owner: "olivierzol", repo: "fob",
                versionPattern: #"^v([0-9]+(?:\.[0-9]+){2})$"#,
                installAssetPattern: #"^fob-[0-9]+(?:\.[0-9]+){2}\.zip$"#,
                installerKind: .zip),
        ])
}
