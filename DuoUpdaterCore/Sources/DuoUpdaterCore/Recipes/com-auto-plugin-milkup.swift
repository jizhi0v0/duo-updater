import Foundation

enum com_auto_plugin_milkup {
    static let bundleID = "com.auto-plugin.milkup"
    static let manualReason = "The official milkup app failed signature verification."

    static let set = AppRecipeSet(
        family: "com-auto-plugin-milkup",
        githubRules: [
            GitHubReleaseRule(
                bundleID: bundleID, owner: "Auto-Plugin", repo: "milkup",
                versionPattern: #"^v([0-9]+\.[0-9]+\.[0-9]+)$"#),
        ])
}
