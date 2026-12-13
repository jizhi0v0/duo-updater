import Foundation

enum com_nkshub_macpad {
    // History: docs/app-audits/com-nkshub-macpad.md#历史与实测
    static let set = AppRecipeSet(
        family: "com-nkshub-macpad",
        githubRules: [
            GitHubReleaseRule(
                bundleID: "com.nkshub.macpad",
                owner: "nks-hub", repo: "nks-macpad",
                versionPattern: #"^v([0-9]+(?:\.[0-9]+){2})$"#,
                installAssetPattern: #"^MacPad-[0-9]+(?:\.[0-9]+){2}-arm64-[0-9a-f]{12}\.zip$"#,
                installerKind: .zip),
        ])
}
