import Foundation

enum io_github_keithxc_DeskPort {
    private static let bundleID = "io.github.keithxc.DeskPort"
    private static let stableTag = #"^v([0-9]+\.[0-9]+\.[0-9]+)$"#

    /// Older DeskPort starts sharing only after its helper sends a display ID.
    /// Starting with 0.4.5, the helper reports ready first and waits for a lease.
    /// An old GUI left running across this update could launch the new helper.
    static func crossesHelperProtocol(_ result: UpdateResult) -> Bool {
        guard result.app.bundleID == bundleID,
              result.remote?.sourceName == "GitHub",
              let installed = result.app.shortVersion,
              let offered = result.remote?.shortVersion
        else { return false }
        return VersionComparator.isNewer("0.4.5", than: installed)
            && !VersionComparator.isNewer("0.4.5", than: offered)
    }

    static func requiresQuit(
        _ result: UpdateResult, processes: [NestedAppGuard.RunningProcess]
    ) -> Bool {
        guard crossesHelperProtocol(result) else { return false }
        let bundle = NestedAppGuard.resolvedPath(result.app.path.path, followMissingBundleLinks: true)
        let executable = bundle + "/Contents/MacOS/DeskPort"
        return processes.contains { $0.matchesExecutable(executable) }
    }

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
