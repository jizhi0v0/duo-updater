import Foundation

enum com_nivorbit_budsy {
    static let bundleID = "com.nivorbit.budsy"
    static let originalID = "com.nivorbit.budsapp"
    static let galaxyID = "com.nivorbit.galaxybuds"
    static let bundleIDs = [bundleID, originalID, galaxyID]
    static let macImage = #"^Budsy-[0-9]+(?:\.[0-9]+)+\.dmg$"#
    private static let stableTag = #"^v([0-9]+(?:\.[0-9]+)+)$"#

    // Budsy uses bold standalone labels for categories and ends with
    // instructions for Homebrew and Nix users. Keep inline bold text intact.
    static func notes(_ body: String) -> String {
        body.replacingOccurrences(
            of: #"(?m)^\*\*Install / upgrade\*\*\r?\n(?:- [^\r\n]+(?:\r?\n|$))+"#,
            with: "", options: .regularExpression
        ).replacingOccurrences(
            of: #"(?m)^\*\*(New|Improved|Fixed)\*\*\r?$"#, with: "## $1", options: .regularExpression)
    }

    // History: docs/app-audits/com-nivorbit-budsy.md#历史与实测
    // Both Galaxy Buds IDs predate Developer ID signing. Show the same
    // successor and notes, but leave the cross-ID move to the user.
    static let set = AppRecipeSet(
        family: "com-nivorbit-budsy",
        changelogs: bundleIDs.map { id in
            ChangelogRecipe(
                bundleID: id,
                source: URL(string: "https://api.github.com/repos/vedatkilic/budsy/releases?per_page=40")!,
                mode: .json, structuredFormat: .gitHubReleases, tagPattern: stableTag)
        },
        githubRules: [
            GitHubReleaseRule(
                bundleID: bundleID, owner: "vedatkilic", repo: "budsy", listPageSize: 40,
                versionPattern: stableTag, candidateScope: .highestVersion,
                installAssetPattern: macImage, installerKind: .dmg),
            GitHubReleaseRule(
                bundleID: originalID, owner: "vedatkilic", repo: "budsy", listPageSize: 40,
                versionPattern: stableTag, candidateScope: .highestVersion, variant: "budsapp"),
            GitHubReleaseRule(
                bundleID: galaxyID, owner: "vedatkilic", repo: "budsy", listPageSize: 40,
                versionPattern: stableTag, candidateScope: .highestVersion, variant: "galaxybuds"),
        ])
}
