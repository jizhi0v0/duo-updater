import Foundation

enum de_leonschwahn_ainnotator {
    // History: docs/app-audits/de-leonschwahn-ainnotator.md#历史与实测
    static let set = AppRecipeSet(
        family: "de-leonschwahn-ainnotator",
        githubRules: [
            GitHubReleaseRule(
                bundleID: "de.leonschwahn.ainnotator",
                owner: "porco-rs", repo: "ainnotator",
                versionPattern: #"^v([0-9]+(?:\.[0-9]+){2})$"#,
                installAssetPattern: #"^AInnotator\.dmg$"#,
                installerKind: .dmg),
        ])
}
