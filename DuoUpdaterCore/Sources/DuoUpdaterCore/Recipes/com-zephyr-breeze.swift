import Foundation

enum com_zephyr_breeze {
    static let bundleID = "com.zephyr.breeze"
    private static let stableTag = #"^v([0-9]+(?:\.[0-9]+)+)$"#

    // History: docs/app-audits/com-zephyr-breeze.md#历史与实测
    // Build numbers can repeat across releases. Compare the short version.
    static let set = AppRecipeSet(
        family: "com-zephyr-breeze",
        changelogs: [
            ChangelogRecipe(
                bundleID: bundleID,
                source: URL(string: "https://api.github.com/repos/breeze-project-org/Breeze/releases?per_page=40")!,
                mode: .json, structuredFormat: .gitHubReleases,
                tagPattern: stableTag),
        ],
        githubRules: [
            GitHubReleaseRule(
                bundleID: bundleID, owner: "breeze-project-org", repo: "Breeze",
                versionPattern: stableTag, candidateScope: .highestVersion,
                installAssetPattern: #"^Breeze-macOS-v[0-9]+(?:\.[0-9]+)+\.dmg$"#,
                installerKind: .dmg, installTrust: .publishedDigestOnly),
        ],
        oneClickGates: [
            // The developer requires a data backup before the 2.x to 3.x migration.
            OneClickGate(
                bundleID: bundleID,
                requirement: .installedVersion(pattern: #"\A(?:[3-9]|[1-9][0-9]+)(?:\.[0-9]+)+\z"#),
                reason: "back up your Breeze data before updating from version 2 to 3 on the release page"),
        ])
}
