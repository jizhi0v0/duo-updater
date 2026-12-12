import Foundation

enum dev_aerolite_Applite {
    // History: docs/app-audits/dev-aerolite-Applite.md#历史与实测
    static let set = AppRecipeSet(
        family: "dev-aerolite-Applite",
        changelogs: [
            ChangelogRecipe(
                bundleID: "dev.aerolite.Applite",
                source: URL(string: "https://api.github.com/repos/milanvarady/Applite/releases?per_page=40")!,
                mode: .json, channel: .stable, structuredFormat: .gitHubReleases,
                tagPattern: #"^v([0-9]+(?:\.[0-9]+){1,2})$"#),
        ])
}
