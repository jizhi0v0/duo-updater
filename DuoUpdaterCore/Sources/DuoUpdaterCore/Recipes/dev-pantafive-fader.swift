import Foundation

enum dev_pantafive_fader {
    // History: docs/app-audits/dev-pantafive-fader.md#历史与实测
    static let set = AppRecipeSet(
        family: "dev-pantafive-fader",
        changelogs: [
            ChangelogRecipe(
                bundleID: "dev.pantafive.fader",
                source: URL(string: "https://api.github.com/repos/pantafive/fader/releases?per_page=40")!,
                mode: .json, channel: .stable, structuredFormat: .gitHubReleases,
                tagPattern: #"^v([0-9]+(?:\.[0-9]+){2})$"#),
        ],
        githubRules: [
            // Pre-Sparkle bundles report build 1. Compare their marketing version
            // to the release tag, not to Sparkle's dotted build number.
            GitHubReleaseRule(
                bundleID: "dev.pantafive.fader",
                owner: "pantafive", repo: "fader",
                versionPattern: #"^v([0-9]+(?:\.[0-9]+){2})$"#,
                installAssetPattern: #"^Fader-[0-9]+(?:\.[0-9]+){2}\.dmg$"#,
                installerKind: .dmg),
        ])
}
