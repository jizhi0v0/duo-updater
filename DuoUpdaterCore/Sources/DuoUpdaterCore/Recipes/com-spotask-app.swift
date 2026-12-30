import Foundation

enum com_spotask_app {
    // History: docs/app-audits/com-spotask-app.md#历史与实测
    static let set = AppRecipeSet(
        family: "com-spotask-app",
        changelogs: [
            ChangelogRecipe(
                bundleID: "com.spotask.app",
                source: URL(string: "https://api.github.com/repos/shiquda/SpotAsk/releases?per_page=40")!,
                mode: .json, channel: .stable, structuredFormat: .gitHubReleases,
                tagPattern: #"^v([0-9]+(?:\.[0-9]+)+)$"#),
        ],
        sparkleFeeds: [
            // SpotAsk 0.2.3 ships without a feed. An explicit feed from the
            // bundle takes precedence over this Apple Silicon default.
            "com.spotask.app": URL(string: "https://github.com/shiquda/SpotAsk/releases/latest/download/appcast-arm64.xml")!,
        ])
}
