import Foundation

enum dev_cresoedit_app {
    // History: docs/app-audits/dev-cresoedit-app.md#历史与实测
    static let set = AppRecipeSet(
        family: "dev-cresoedit-app",
        changelogs: [
            ChangelogRecipe(
                bundleID: "dev.cresoedit.app",
                source: URL(string: "https://api.github.com/repos/cresohq/cresoedit/releases?per_page=40")!,
                mode: .json, channel: .stable, structuredFormat: .gitHubReleases,
                tagPattern: #"^v([0-9]+(?:\.[0-9]+)+)$"#),
        ])
}
