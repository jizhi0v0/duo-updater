import Foundation

enum com_retty_app {
    static let set = AppRecipeSet(
        family: "com-retty-app",
        githubRules: [
            // History: docs/app-audits/com-retty-app.md
            // The short version follows the tag. CFBundleVersion stays at 1.
            GitHubReleaseRule(
                bundleID: "com.retty.app",
                owner: "qiudaomao", repo: "Retty",
                versionPattern: #"^v([0-9]+\.[0-9]+\.[0-9]+)$"#,
                installAssetPattern: #"^Retty-macos-arm64\.tar\.gz$"#,
                installerKind: .tarGz,
                installTrust: .publishedDigestOnly),
        ])
}
