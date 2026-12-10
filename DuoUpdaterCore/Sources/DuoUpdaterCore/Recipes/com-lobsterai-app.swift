import Foundation

enum com_lobsterai_app {
    // History: docs/app-audits/com-lobsterai-app.md#历史与实测
    static let set = AppRecipeSet(
        family: "com-lobsterai-app",
        githubRules: [
            GitHubReleaseRule(
                bundleID: "com.lobsterai.app", owner: "netease-youdao", repo: "LobsterAI",
                versionPattern: #"^v?([0-9]+(?:\.[0-9]+){2})$"#, candidateScope: .highestVersion,
                installAssetPattern: #"^LobsterAI--mac-arm64\.dmg$"#, installerKind: .dmg),
        ])
}
