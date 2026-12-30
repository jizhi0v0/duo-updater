import Foundation

enum app_amlun_sweep {
    // History: docs/app-audits/app-amlun-sweep.md#历史与实测
    static let set = AppRecipeSet(
        family: "app-amlun-sweep",
        changelogs: [
            ChangelogRecipe(
                bundleID: "app.amlun.sweep",
                source: URL(string: "https://api.github.com/repos/amlun/sweep/releases?per_page=40")!,
                mode: .json, channel: .stable, structuredFormat: .gitHubReleases,
                tagPattern: #"^v([0-9]+(?:\.[0-9]+)+)$"#),
        ])
}
