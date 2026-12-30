import Foundation

enum com_crissun_seven {
    // History: docs/app-audits/com-crissun-seven.md#历史与实测
    static let set = AppRecipeSet(
        family: "com-crissun-seven",
        changelogs: [
            ChangelogRecipe(
                bundleID: "com.crissun.seven",
                source: URL(string: "https://api.github.com/repos/crismakes/Seven/releases?per_page=40")!,
                mode: .json, channel: .stable, structuredFormat: .gitHubReleases,
                tagPattern: #"^v([0-9]+(?:\.[0-9]+)+)$"#),
        ],
        supersededFeeds: [
            // The universal feed stops at 0.21.0. Seven now selects the arm64 feed at runtime.
            "com.crissun.seven": SparkleFeedCatalog.SupersededFeed(
                declared: URL(string: "https://raw.githubusercontent.com/crismakes/Seven/main/appcast.xml")!,
                live: URL(string: "https://raw.githubusercontent.com/crismakes/Seven/main/appcast-arm64.xml")!),
        ])
}
