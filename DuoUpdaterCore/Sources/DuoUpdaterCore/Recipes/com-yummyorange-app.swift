import Foundation

enum com_yummyorange_app {
    // History: docs/app-audits/com-yummyorange-app.md#历史与实测
    static let set = AppRecipeSet(
        family: "com-yummyorange-app",
        githubRules: [
            GitHubReleaseRule(
                bundleID: "com.yummyorange.app",
                owner: "furqan4545", repo: "yummyorange",
                versionPattern: #"^v([0-9]+(?:\.[0-9]+){2})$"#,
                installAssetPattern: #"^YummyOrange\.dmg$"#,
                installerKind: .dmg),
        ])
}
