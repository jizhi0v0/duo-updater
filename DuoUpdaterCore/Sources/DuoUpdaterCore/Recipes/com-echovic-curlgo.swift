import Foundation

enum com_echovic_curlgo {
    // History: docs/app-audits/com-echovic-curlgo.md#历史与实测
    static let set = AppRecipeSet(
        family: "com-echovic-curlgo",
        changelogs: [
            ChangelogRecipe(
                bundleID: "com.echovic.curlgo",
                source: URL(string: "https://api.github.com/repos/echoVic/curlgo/releases?per_page=40")!,
                mode: .json, channel: .stable, structuredFormat: .gitHubReleases,
                tagPattern: #"^v([0-9]+(?:\.[0-9]+)+)$"#),
        ],
        // The first releases predate MyGo. Copies that declare a feed use it first.
        githubRules: [
            GitHubReleaseRule(
                bundleID: "com.echovic.curlgo",
                owner: "echoVic", repo: "curlgo",
                versionPattern: #"^v([0-9]+(?:\.[0-9]+)+)$"#,
                installAssetPattern: #"^curlgo-[0-9]+(?:\.[0-9]+)+-arm64\.dmg$"#,
                installerKind: .dmg),
        ])
}
