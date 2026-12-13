import Foundation

enum click_ciromaciel_screenshots {
    // History: docs/app-audits/click-ciromaciel-screenshots.md#历史与实测
    static let set = AppRecipeSet(
        family: "click-ciromaciel-screenshots",
        githubRules: [
            GitHubReleaseRule(
                bundleID: "click.ciromaciel.screenshots",
                owner: "ciro-maciel", repo: "screenshots",
                versionPattern: #"^v([0-9]+(?:\.[0-9]+){2})$"#,
                installAssetPattern: #"^Screenshots-[0-9]+(?:\.[0-9]+){2}-macos\.dmg$"#,
                installerKind: .dmg),
        ])
}
