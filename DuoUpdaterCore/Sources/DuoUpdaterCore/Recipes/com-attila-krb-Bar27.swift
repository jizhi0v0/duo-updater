import Foundation

enum com_attila_krb_Bar27 {
    // History: docs/app-audits/com-attila-krb-Bar27.md#历史与实测
    static let set = AppRecipeSet(
        family: "com-attila-krb-Bar27",
        githubRules: [
            GitHubReleaseRule(
                bundleID: "com.attila-krb.Bar27",
                owner: "ATTILA-KRB", repo: "bar27",
                versionPattern: #"^v([0-9]+(?:\.[0-9]+){2})$"#,
                installAssetPattern: #"^Bar27-[0-9]+(?:\.[0-9]+){2}\.zip$"#,
                installerKind: .zip),
        ])
}
