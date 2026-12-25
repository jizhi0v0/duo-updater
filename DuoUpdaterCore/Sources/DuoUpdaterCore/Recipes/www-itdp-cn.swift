import Foundation

enum www_itdp_cn {
    static let bundleID = "www.itdp.cn"
    static let manualReason = "The official Notepad-- app failed signature verification."

    // History: docs/app-audits/www-itdp-cn.md#历史与实测
    static let set = AppRecipeSet(
        family: "www-itdp-cn",
        githubRules: [
            GitHubReleaseRule(
                bundleID: bundleID, owner: "cxasm", repo: "notepad--",
                versionPattern: #"^notepad-v([0-9]+\.[0-9]+\.[0-9]+)$"#),
        ])
}
