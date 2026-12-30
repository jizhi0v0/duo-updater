import Foundation

enum com_cleanzo_app {
    // History: docs/app-audits/com-cleanzo-app.md#历史与实测
    static let set = AppRecipeSet(
        family: "com-cleanzo-app",
        changelogs: [
            ChangelogRecipe(
                bundleID: "com.cleanzo.app",
                source: URL(string: "https://api.github.com/repos/echoVic/cleanzo/releases?per_page=40")!,
                mode: .json, channel: .stable, structuredFormat: .gitHubReleases,
                tagPattern: #"^v([0-9]+(?:\.[0-9]+)+)$"#),
        ],
        // The first releases predate MyGo. Copies that declare a feed use it first.
        githubRules: [
            GitHubReleaseRule(
                bundleID: "com.cleanzo.app",
                owner: "echoVic", repo: "cleanzo",
                versionPattern: #"^v([0-9]+(?:\.[0-9]+)+)$"#,
                installAssetPattern: #"^cleanzo-[0-9]+(?:\.[0-9]+)+-arm64\.dmg$"#,
                installerKind: .dmg),
        ])
}
