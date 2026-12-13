import Foundation

enum com_apoorvdarshan_coincide {
    // History: docs/app-audits/com-apoorvdarshan-coincide.md#历史与实测
    static let set = AppRecipeSet(
        family: "com-apoorvdarshan-coincide",
        githubRules: [
            GitHubReleaseRule(
                bundleID: "com.apoorvdarshan.coincide",
                owner: "apoorvdarshan", repo: "coincide",
                versionPattern: #"^v([0-9]+(?:\.[0-9]+){2})$"#,
                installAssetPattern: #"^Coincide-[0-9]+(?:\.[0-9]+){2}\.dmg$"#,
                installerKind: .dmg),
        ])
}
