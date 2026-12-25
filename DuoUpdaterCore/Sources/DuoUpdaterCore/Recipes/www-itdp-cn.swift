import Foundation

enum www_itdp_cn {
    static let bundleID = "www.itdp.cn"
    static let manualReason = "The official Notepad-- app failed signature verification."

    static let set = AppRecipeSet(
        family: "www-itdp-cn",
        githubRules: [
            GitHubReleaseRule(
                bundleID: bundleID, owner: "cxasm", repo: "notepad--",
                versionPattern: #"^notepad-v([0-9]+\.[0-9]+\.[0-9]+)$"#),
        ])
}
