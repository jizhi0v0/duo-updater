import Foundation

enum local_splat {
    // History: docs/app-audits/local-splat.md#历史与实测
    static let set = AppRecipeSet(
        family: "local-splat",
        changelogs: [
            ChangelogRecipe(
                bundleID: "local.splat",
                source: URL(string: "https://api.github.com/repos/sventmueller/splat/releases?per_page=40")!,
                mode: .json, channel: .stable, structuredFormat: .gitHubReleases,
                tagPattern: #"^v([0-9]+(?:\.[0-9]+){2})$"#),
        ],
        sparkleFeeds: [
            "local.splat": URL(string: "https://raw.githubusercontent.com/sventmueller/splat/main/dist/appcast.xml")!,
        ])
}
