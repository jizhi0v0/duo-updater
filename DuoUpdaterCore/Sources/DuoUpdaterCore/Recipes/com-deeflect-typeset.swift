import Foundation

enum com_deeflect_typeset {
    // History: docs/app-audits/com-deeflect-typeset.md#历史与实测
    static let set = AppRecipeSet(
        family: "com-deeflect-typeset",
        githubRules: [
            GitHubReleaseRule(
                bundleID: "com.deeflect.typeset",
                owner: "deeflect", repo: "typeset",
                versionPattern: #"^v([0-9]+(?:\.[0-9]+){2})$"#,
                installAssetPattern: #"^Typeset-[0-9]+(?:\.[0-9]+){2}\.dmg$"#,
                installerKind: .dmg),
        ])
}
