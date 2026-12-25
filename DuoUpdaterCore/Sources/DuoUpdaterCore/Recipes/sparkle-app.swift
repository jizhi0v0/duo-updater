import Foundation

enum sparkle_app {
    static let bundleID = "sparkle.app"
    static let manualReason = "The official Sparkle installer checked for this integration was unsigned."

    // History: docs/app-audits/sparkle-app.md#历史与实测
    static let set = AppRecipeSet(
        family: "sparkle-app",
        githubRules: [
            GitHubReleaseRule(
                bundleID: bundleID, owner: "xishang0128", repo: "sparkle",
                versionPattern: #"^([0-9]+\.[0-9]+\.[0-9]+)$"#),
        ])
}
