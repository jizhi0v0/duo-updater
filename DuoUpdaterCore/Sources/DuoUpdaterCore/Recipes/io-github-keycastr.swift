import Foundation

enum io_github_keycastr {
    static let set = AppRecipeSet(
        family: "io-github-keycastr",
        changelogs: [
            // History: docs/app-audits/io-github-keycastr.md#历史与实测
            // The Sparkle appcast supplies signed updates. The matching GitHub
            // release bodies supply the notes for the same stable versions.
            ChangelogRecipe(
                bundleID: "io.github.keycastr",
                source: URL(string: "https://api.github.com/repos/keycastr/keycastr/releases?per_page=40")!,
                mode: .json,
                maxEntries: 20,
                channel: .stable,
                structuredFormat: .gitHubReleases,
                tagPattern: #"^v([0-9]+(?:\.[0-9]+){2})$"#),
        ],
        githubRules: [
            // Older unsigned releases used the original author's identifier
            // and retired HTTP appcast. Offer the vendor's release page only.
            GitHubReleaseRule(
                bundleID: "net.stephendeken.KeyCastr",
                owner: "keycastr", repo: "keycastr",
                versionPattern: #"^v([0-9]+(?:\.[0-9]+){2})$"#),
        ])
}
