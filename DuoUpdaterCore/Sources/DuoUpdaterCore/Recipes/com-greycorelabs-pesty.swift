import Foundation

enum com_greycorelabs_pesty {
    // History: docs/app-audits/com-greycorelabs-pesty.md#历史与实测
    static let set = AppRecipeSet(
        family: "com-greycorelabs-pesty",
        githubRules: [
            GitHubReleaseRule(
                bundleID: "com.greycorelabs.pesty",
                owner: "momenbasel", repo: "pesty",
                versionPattern: #"^v([0-9]+(?:\.[0-9]+){2})$"#,
                installAssetPattern: #"^Pesty-[0-9]+(?:\.[0-9]+){2}\.dmg$"#,
                installerKind: .dmg),
        ])
}
