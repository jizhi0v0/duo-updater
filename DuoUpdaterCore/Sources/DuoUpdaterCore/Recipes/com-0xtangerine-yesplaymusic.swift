import Foundation

enum com_0xtangerine_yesplaymusic {
    private static let bundleID = "com.0xtangerine.yesplaymusic"

    private static let electronID = "com.electron.yesplaymusic"
    private static let flutterTag = #"^v((?:[3-9]|[1-9][0-9]+)(?:\.[0-9]+){2})$"#
    private static let history = URL(string: "https://api.github.com/repos/qier222/YesPlayMusic/releases?per_page=40")!

    // History: docs/app-audits/com-0xtangerine-yesplaymusic.md#历史与实测
    // Official Flutter builds bind the Sparkle feed at runtime. Earlier
    // Electron and R3PLAY products on the same repository have their own IDs.
    static let set = AppRecipeSet(
        family: "com-0xtangerine-yesplaymusic",
        changelogs: [
            ChangelogRecipe(
                bundleID: bundleID, source: history, mode: .json, channel: .stable,
                structuredFormat: .gitHubReleases, tagPattern: flutterTag),
            ChangelogRecipe(
                bundleID: electronID, source: history, mode: .json, channel: .stable,
                structuredFormat: .gitHubReleases, tagPattern: flutterTag),
        ],
        // The publisher sends Electron users to the release page. Its
        // latest-mac.yml deliberately has no working replacement archive.
        githubRules: [
            GitHubReleaseRule(
                bundleID: electronID, owner: "qier222", repo: "YesPlayMusic",
                versionPattern: flutterTag, candidateScope: .highestVersion),
        ],
        sparkleFeeds: [
            bundleID: URL(string: "https://github.com/qier222/YesPlayMusic/releases/latest/download/appcast-macos.xml")!,
        ])
}
