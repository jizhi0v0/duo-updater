import Foundation

enum com_joshlin_itspaint {
    // History: docs/app-audits/com-joshlin-itspaint.md#历史与实测
    static let set = AppRecipeSet(
        family: "com-joshlin-itspaint",
        githubRules: [
            GitHubReleaseRule(
                bundleID: "com.joshlin.itspaint",
                owner: "joshlin2201", repo: "itspaint",
                versionPattern: #"^v([0-9]+(?:\.[0-9]+){2})$"#,
                installAssetPattern: #"^ItsPaint-[0-9]+(?:\.[0-9]+){2}\.dmg$"#,
                installerKind: .dmg),
        ])
}
