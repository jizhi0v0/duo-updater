import Foundation

enum com_acerola_hagimi_monitor_direct {
    // History: docs/app-audits/com-acerola-hagimi-monitor-direct.md#历史与实测
    static let set = AppRecipeSet(
        family: "com-acerola-hagimi-monitor-direct",
        changelogs: [
            ChangelogRecipe(
                bundleID: "com.acerola.hagimi-monitor.direct",
                source: URL(string: "https://api.github.com/repos/Acerola-1/hagimi-monitor/releases?per_page=40")!,
                mode: .json, channel: .stable, structuredFormat: .gitHubReleases,
                tagPattern: #"^v([0-9]+(?:\.[0-9]+)+)$"#),
        ],
        // v0.1.0 and v0.2.0 lack a Team ID. Detect their replacement
        // without crossing IDs. GitHubReleasesSource skips App Store copies.
        githubRules: [
            GitHubReleaseRule(
                bundleID: "com.acerola.hagimi-monitor", owner: "Acerola-1", repo: "hagimi-monitor",
                versionPattern: #"^v([0-9]+(?:\.[0-9]+)+)$"#),
        ],
        // Only the direct edition. The original unsuffixed ID is now the store edition.
        sparkleFeeds: [
            "com.acerola.hagimi-monitor.direct": URL(string: "https://acerola-1.github.io/hagimi-monitor/appcast.xml")!,
        ])
}
