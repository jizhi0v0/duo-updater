import Foundation

enum dev_aoyama_changes {
    private static let releaseTag = #"^v([0-9]+(?:\.[0-9]+)+)$"#

    // History: docs/app-audits/dev-aoyama-changes.md#历史与实测
    static let set = AppRecipeSet(
        family: "dev-aoyama-changes",
        githubRules: [
            GitHubReleaseRule(
                bundleID: "dev.aoyama.changes", owner: "maoyama", repo: "Changes",
                versionPattern: releaseTag, installAssetPattern: #"^Changes\.zip$"#,
                installerKind: .zip),
            // Tempo has its own bundle ID and ZIP. Read its tag prefix directly
            // so newer Changes releases can't push Tempo out of the list window.
            GitHubReleaseRule(
                bundleID: "dev.aoyama.tempo", owner: "maoyama", repo: "Changes",
                usePrereleases: true, versionPattern: releaseTag,
                installAssetPattern: #"^Tempo\.zip$"#, installerKind: .zip,
                variant: "tempo", tagRefPrefix: "v1."),
        ])
}
