import Foundation

enum com_clipy_app_Clipy {
    // History: docs/app-audits/com-clipy-app-Clipy.md#历史与实测
    static let set = AppRecipeSet(
        family: "com-clipy-app-Clipy",
        changelogs: [
            ChangelogRecipe(
                bundleID: "com.clipy-app.Clipy",
                source: URL(string: "https://api.github.com/repos/Clipy/Clipy/releases?per_page=40")!,
                mode: .json, channel: .stable, structuredFormat: .gitHubReleases,
                tagPattern: #"^([0-9]+(?:\.[0-9]+){2})$"#),
        ])
}
