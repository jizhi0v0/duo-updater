import Foundation

enum com_livetranslator_app {
    // History: docs/app-audits/com-livetranslator-app.md#历史与实测
    static let set = AppRecipeSet(
        family: "com-livetranslator-app",
        githubRules: [
            GitHubReleaseRule(
                bundleID: "com.livetranslator.app",
                owner: "umutcetinkaya", repo: "live-translator",
                versionPattern: #"^v([0-9]+(?:\.[0-9]+){2})$"#,
                installAssetPattern: #"^LiveTranslator-v[0-9]+(?:\.[0-9]+){2}-macOS\.dmg$"#,
                installerKind: .dmg),
        ])
}
