import Foundation

enum xyz_nextalone_nagram_desktop {
    static let bundleID = "xyz.nextalone.nagram.desktop"
    private static let version = #"[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+"#
    private static let stableTag = #"^v(\#(version))$"#
    private static let publicTag = #"^v(\#(version))(?:-beta)?$"#
    private static let archive = #"^Nagram-\#(version)(?:-beta)?-macos\.zip$"#

    // History: docs/app-audits/xyz-nextalone-nagram-desktop.md#历史与实测
    static let set = AppRecipeSet(
        family: "xyz-nextalone-nagram-desktop",
        githubRules: [
            GitHubReleaseRule(
                bundleID: bundleID, owner: "NextAlone", repo: "Nagram-Qt",
                versionPattern: stableTag, candidateScope: .highestVersion,
                installAssetPattern: archive, installerKind: .zip,
                installTrust: .publishedDigestOnly),
            GitHubReleaseRule(
                bundleID: bundleID, owner: "NextAlone", repo: "Nagram-Qt",
                usePrereleases: true, versionPattern: publicTag, candidateScope: .highestVersion,
                installedTagPrefix: "v", installAssetPattern: archive, installerKind: .zip,
                installTrust: .publishedDigestOnly, channel: .beta),
        ],
        githubChannelProofs: [
            // Beta subscribers also receive newer stable releases.
            ChannelProofKey(bundleID, .beta): .recipeAnchor(#"^true$"#, in: ["usePrereleases"]),
        ])

    static func assets(
        for release: GitHubReleasesSource.Release, rule: GitHubReleaseRule
    ) -> [(name: String, url: URL, size: Int64?)] {
        guard VendorProbeRecipe.extractVersion(from: release.tag, pattern: rule.versionPattern) != nil,
              release.hasExplicitReleaseState, !release.isDraft,
              release.isPrerelease == release.tag.hasSuffix("-beta")
        else { return [] }
        let name = "Nagram-\(release.tag.dropFirst())-macos.zip"
        let url = URL(string: "https://github.com/\(rule.slug)/releases/download/\(release.tag)/\(name)")
        return release.assets.filter { $0.url == url && $0.name == name }
    }
}
