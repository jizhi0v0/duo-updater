import Foundation

enum dev_ftop_app {
    // History: docs/app-audits/dev-ftop-app.md#历史与实测
    static let set = AppRecipeSet(
        family: "dev-ftop-app",
        githubRules: [
            GitHubReleaseRule(
                bundleID: "dev.ftop.app",
                owner: "Nongfsq", repo: "ftop",
                versionPattern: #"^v([0-9]+(?:\.[0-9]+){2})$"#,
                installAssetPattern: #"^Ftop-[0-9]+(?:\.[0-9]+){2}-arm64\.zip$"#,
                installerKind: .zip),
        ])
}
