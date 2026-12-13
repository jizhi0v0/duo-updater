import Foundation

enum com_gstory_cinetry {
    static let bundleID = "com.gstory.cinetry"
    private static let stableTag = #"^([0-9]+(?:\.[0-9]+){2})$"#

    // The vendor added a Mac updater in 0.7.7. Older releases can
    // only hand a deferred update to the download page.
    static func needsReleasePage(_ app: InstalledApp) -> Bool {
        guard app.bundleID == bundleID, let version = app.shortVersion else { return false }
        return VersionComparator.compare(version, "0.7.7") == .orderedAscending
    }

    // History: docs/app-audits/com-gstory-cinetry.md#历史与实测
    // The build following + appears in the DMG name but not in the tag.
    static let set = AppRecipeSet(
        family: "com-gstory-cinetry",
        changelogs: [
            ChangelogRecipe(
                bundleID: bundleID,
                source: URL(string: "https://api.github.com/repos/gstory0404/Cinetry/releases?per_page=40")!,
                mode: .json, excludedChannels: [.preview], structuredFormat: .gitHubReleases,
                tagPattern: stableTag),
        ],
        githubRules: [
            GitHubReleaseRule(
                bundleID: bundleID, owner: "gstory0404", repo: "Cinetry",
                versionPattern: stableTag, candidateScope: .highestVersion,
                installAssetPattern: #"^Cinetry_[0-9]+(?:\.[0-9]+){2}\+[0-9]+_macos\.dmg$"#,
                installerKind: .dmg, installTrust: .publishedDigestOnly),
        ],
        oneClickGates: [
            // Public previews use a fourth numeric component, without a beta suffix.
            OneClickGate(
                bundleID: bundleID,
                requirement: .installedVersion(pattern: #"\A[0-9]+\.[0-9]+\.[0-9]+\z"#),
                reason: "use Cinetry’s own updater for preview builds"),
        ])
}
