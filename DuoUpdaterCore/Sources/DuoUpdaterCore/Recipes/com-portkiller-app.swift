import Foundation

enum com_portkiller_app {
    // History: docs/app-audits/com-portkiller-app.md#历史与实测
    static let set = AppRecipeSet(
        family: "com-portkiller-app",
        changelogs: [
            ChangelogRecipe(
                bundleID: "com.portkiller.app",
                source: URL(string: "https://api.github.com/repos/productdevbook/port-killer/releases?per_page=40")!,
                mode: .json, channel: .stable, structuredFormat: .gitHubReleases,
                tagPattern: #"^v([0-9]+(?:\.[0-9]+){2})$"#),
        ],
        sparkleFeeds: [
            "com.portkiller.app": URL(string: "https://raw.githubusercontent.com/productdevbook/port-killer/main/appcast.xml")!,
        ])
}
