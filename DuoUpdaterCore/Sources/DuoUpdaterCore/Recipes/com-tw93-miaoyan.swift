import Foundation

enum com_tw93_miaoyan {
    static let set = AppRecipeSet(
        family: "com-tw93-miaoyan",
        githubRules: [
            // History: docs/app-audits/com-tw93-miaoyan.md#历史与实测
            // The original mixed-case ID used retired feeds and a revoked signer.
            // Its replacement has a different signed ID and requires a manual update.
            GitHubReleaseRule(
                bundleID: "com.tw93.MiaoYan",
                owner: "tw93", repo: "MiaoYan",
                versionPattern: #"^V([0-9]+(?:\.[0-9]+){2})$"#),
        ])
}
