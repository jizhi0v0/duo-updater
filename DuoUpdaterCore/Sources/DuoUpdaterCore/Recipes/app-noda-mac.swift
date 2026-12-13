import Foundation

enum app_noda_mac {
    // History: docs/app-audits/app-noda-mac.md#历史与实测
    static let set = AppRecipeSet(
        family: "app-noda-mac",
        githubRules: [
            GitHubReleaseRule(
                bundleID: "app.noda.mac", owner: "woodti", repo: "noda",
                versionPattern: #"^v([0-9]+(?:\.[0-9]+)+)$"#,
                installAssetPattern: #"^Noda-[0-9]+(?:\.[0-9]+)+-arm64\.dmg$"#,
                installerKind: .dmg),
        ])
}
