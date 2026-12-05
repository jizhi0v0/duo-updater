import Foundation

enum io_github_nuttyartist_notes {
    // History: docs/app-audits/io-github-nuttyartist-notes.md#历史与实测
    static let set = AppRecipeSet(
        family: "io-github-nuttyartist-notes",
        githubRules: [
            GitHubReleaseRule(
                bundleID: "io.github.nuttyartist.notes", owner: "nuttyartist", repo: "notes",
                versionPattern: #"^v([0-9]+(?:\.[0-9]+)+)$"#,
                installAssetPattern: #"^Notes\.[0-9]+(?:\.[0-9]+)+\.dmg$"#,
                installerKind: .dmg),
        ])
}
