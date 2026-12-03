import Foundation

enum io_github_keithxc_DeskPort {
    private static let bundleID = "io.github.keithxc.DeskPort"
    private static let stableTag = #"^v([0-9]+\.[0-9]+\.[0-9]+)$"#

    static let set = AppRecipeSet(
        family: "io-github-keithxc-DeskPort",
        changelogs: [
            ChangelogRecipe(
                bundleID: bundleID,
                source: URL(string: "https://api.github.com/repos/keithxc/deskport/releases?per_page=40")!,
                mode: .json,
                structuredFormat: .gitHubReleases,
                tagPattern: stableTag),
        ],
        githubRules: [
            // DeskPort's updater follows GitHub's latest stable release, including
            // from its older RC packages. The cask-owned copy is resolved by Brew.
            GitHubReleaseRule(
                bundleID: bundleID,
                owner: "keithxc", repo: "deskport",
                versionPattern: stableTag,
                installAssetPattern: #"^DeskPort-[0-9]+\.[0-9]+\.[0-9]+-macos-arm64(?:-r[0-9]+)?\.zip$"#,
                installerKind: .zip),
        ])
}
