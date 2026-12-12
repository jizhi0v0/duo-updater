import Foundation

enum com_nebula_clashmi {
    static let bundleID = "com.nebula.clashmi"
    private static let tag = #"^v([0-9]+(?:\.[0-9]+){3})$"#
    private static let history = URL(string: "https://api.github.com/repos/KaringX/clashmi/releases?per_page=40")!

    private static let archive = #"^clashmi_[0-9]+(?:\.[0-9]+){3}_macos_universal\.dmg$"#

    // GitHub tags include the build. Preview and stable copies can have the
    // same short version, e.g. 1.0.34 builds 2002 and 2003.
    static func releaseVersion(_ short: String, build: String?) -> String {
        guard let build, let version = VendorProbeRecipe.extractVersion(
            from: "v\(short).\(build)", pattern: tag) else { return short }
        return version
    }

    // History: docs/app-audits/com-nebula-clashmi.md#历史与实测
    static let set = AppRecipeSet(
        family: "com-nebula-clashmi",
        changelogs: [
            ChangelogRecipe(
                bundleID: bundleID, source: history, mode: .json,
                maxEntries: 20, channel: .stable, structuredFormat: .gitHubReleases,
                tagPattern: tag),
            ChangelogRecipe(
                bundleID: bundleID, source: history, mode: .json,
                maxEntries: 40, channel: .beta, includesPromotedStable: true,
                structuredFormat: .gitHubReleases, tagPattern: tag),
        ],
        githubRules: [
            GitHubReleaseRule(
                bundleID: bundleID, owner: "KaringX", repo: "clashmi",
                versionPattern: tag,
                installAssetPattern: archive, installerKind: .dmg),
            GitHubReleaseRule(
                bundleID: bundleID, owner: "KaringX", repo: "clashmi",
                usePrereleases: true, versionPattern: tag,
                candidateScope: .highestVersion, installedTagPrefix: "v",
                installAssetPattern: archive, installerKind: .dmg,
                channel: .beta),
        ],
        githubChannelProofs: [
            // A preview follows the next release, including a stable graduation.
            ChannelProofKey(bundleID, .beta): .recipeAnchor(#"^highestVersion$"#, in: ["candidateScope"]),
        ])
}
