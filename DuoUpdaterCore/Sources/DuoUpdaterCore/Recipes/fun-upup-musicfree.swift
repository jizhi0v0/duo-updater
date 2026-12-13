import Foundation

enum fun_upup_musicfree {
    static let bundleID = "fun.upup.musicfree"
    private static let stableTag = #"^v([0-9]+(?:\.[0-9]+)+)$"#
    private static let betaTag = #"^v([0-9]+(?:\.[0-9]+)+(?:-beta\.[0-9]+)?)$"#
    private static let history = URL(string: "https://api.github.com/repos/maotoumao/MusicFreeDesktop/releases?per_page=40")!

    // History: docs/app-audits/fun-upup-musicfree.md#历史与实测
    static let set = AppRecipeSet(
        family: "fun-upup-musicfree",
        changelogs: [
            ChangelogRecipe(
                bundleID: bundleID, source: history, mode: .json,
                channel: .stable, structuredFormat: .gitHubReleases, tagPattern: stableTag),
            ChangelogRecipe(
                bundleID: bundleID, source: history, mode: .json,
                channel: .beta, includesPromotedStable: true,
                structuredFormat: .gitHubReleases, tagPattern: betaTag),
        ],
        githubRules: [
            GitHubReleaseRule(
                bundleID: bundleID, owner: "maotoumao", repo: "MusicFreeDesktop",
                versionPattern: stableTag, candidateScope: .highestVersion,
                installAssetPattern: #"^MusicFree-[0-9]+(?:\.[0-9]+)+-darwin-arm64\.dmg$"#,
                installerKind: .dmg, installTrust: .publishedDigestOnly),
            // The beta DMG retains Electron's signing identifier and fails
            // strict verification. Let beta users see the stable graduation.
            GitHubReleaseRule(
                bundleID: bundleID, owner: "maotoumao", repo: "MusicFreeDesktop",
                usePrereleases: true, versionPattern: betaTag,
                candidateScope: .highestVersion, channel: .beta),
        ])
}
