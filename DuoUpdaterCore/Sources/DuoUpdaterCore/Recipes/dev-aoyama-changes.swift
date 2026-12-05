import Foundation

enum dev_aoyama_changes {
    static let changesBundleID = "dev.aoyama.changes"
    static let tempoBundleID = "dev.aoyama.tempo"
    private static let releaseTag = #"^v([0-9]+(?:\.[0-9]+)+)$"#

    // History: docs/app-audits/dev-aoyama-changes.md#历史与实测
    static let set = AppRecipeSet(
        family: "dev-aoyama-changes",
        githubRules: [
            GitHubReleaseRule(
                bundleID: changesBundleID, owner: "maoyama", repo: "Changes",
                versionPattern: releaseTag, installAssetPattern: #"^Changes\.zip$"#,
                installerKind: .zip),
            // Tempo has its own bundle ID and ZIP. Read its tag prefix directly
            // so newer Changes releases can't push Tempo out of the list window.
            GitHubReleaseRule(
                bundleID: tempoBundleID, owner: "maoyama", repo: "Changes",
                versionPattern: releaseTag,
                installAssetPattern: #"^Tempo\.zip$"#, installerKind: .zip,
                variant: "tempo", tagRefPrefix: "v1."),
        ])
}
