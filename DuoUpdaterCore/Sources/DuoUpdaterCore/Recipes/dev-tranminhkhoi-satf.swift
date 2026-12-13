import Foundation

enum dev_tranminhkhoi_satf {
    // History: docs/app-audits/dev-tranminhkhoi-satf.md#历史与实测
    static let set = AppRecipeSet(
        family: "dev-tranminhkhoi-satf",
        githubRules: [
            GitHubReleaseRule(
                bundleID: "dev.tranminhkhoi.satf",
                owner: "tran-minh-khoi", repo: "SATF",
                versionPattern: #"^v([0-9]+(?:\.[0-9]+){2})$"#,
                installAssetPattern: #"^SATF-[0-9]+(?:\.[0-9]+){2}\.dmg$"#,
                installerKind: .dmg),
        ])
}
