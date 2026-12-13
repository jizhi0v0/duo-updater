import Foundation

enum com_pantafive_stenografista {
    // History: docs/app-audits/com-pantafive-stenografista.md#历史与实测
    static let set = AppRecipeSet(
        family: "com-pantafive-stenografista",
        changelogs: [
            ChangelogRecipe(
                bundleID: "com.pantafive.stenografista",
                source: URL(string: "https://api.github.com/repos/pantafive/stenografista/releases?per_page=40")!,
                mode: .json, channel: .stable, structuredFormat: .gitHubReleases,
                tagPattern: #"^v([0-9]+(?:\.[0-9]+){2})$"#),
        ])
}
