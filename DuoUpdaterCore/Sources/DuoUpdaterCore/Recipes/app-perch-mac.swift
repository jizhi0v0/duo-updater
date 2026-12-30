import Foundation

enum app_perch_mac {
    // History: docs/app-audits/app-perch-mac.md#历史与实测
    static let set = AppRecipeSet(
        family: "app-perch-mac",
        changelogs: [
            ChangelogRecipe(
                bundleID: "app.perch.mac",
                source: URL(string: "https://api.github.com/repos/asafofer/perch/releases?per_page=40")!,
                mode: .json, channel: .stable, structuredFormat: .gitHubReleases,
                tagPattern: #"^v([0-9]+(?:\.[0-9]+)+)$"#),
        ])
}
