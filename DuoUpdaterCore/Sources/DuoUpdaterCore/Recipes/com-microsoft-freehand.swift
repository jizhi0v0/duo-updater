import Foundation

enum com_microsoft_freehand {
    static let bundleID = "com.microsoft.freehand"
    private static let releaseVersion = #"[0-9]+\.[0-9]+\.[0-9]+(?:-[0-9A-Za-z]+(?:[.-][0-9A-Za-z]+)*)?"#
    private static let releaseTag = #"^v(\#(releaseVersion))$"#

    static let set = AppRecipeSet(
        family: "com-microsoft-freehand",
        // History: docs/app-audits/com-microsoft-freehand.md#历史与实测
        changelogs: [
            ChangelogRecipe(
                bundleID: bundleID,
                source: URL(string: "https://api.github.com/repos/microsoft/FreeHand/releases?per_page=40")!,
                mode: .json,
                channel: .preview,
                includesPromotedStable: true,
                structuredFormat: .gitHubReleases,
                tagPattern: releaseTag),
        ],
        githubRules: [
            // The desktop updater includes GitHub prereleases for Preview and
            // offers the arm64 DMG for unsigned builds. See the app audit.
            GitHubReleaseRule(
                bundleID: bundleID,
                owner: "microsoft", repo: "FreeHand",
                usePrereleases: true,
                versionPattern: releaseTag,
                candidateScope: .highestVersion,
                installAssetPattern: #"^Freehand-\#(releaseVersion)-arm64\.dmg$"#,
                installerKind: .dmg,
                installTrust: .publishedDigestOnly,
                channel: .preview),
        ],
        githubChannelProofs: [
            // Preview and Stable use the same filenames. The release list
            // includes both for Preview, matching upstream's own selection.
            ChannelProofKey(bundleID, .preview):
                .recipeAnchor(#"^true$|^highestVersion$"#, in: ["usePrereleases", "candidateScope"]),
        ])

    private struct PackageMetadata: Decodable {
        let freehandUpdateChannel: String?
    }

    static func resolveChannel(bundleURL: URL?, installedVersion: String?) -> ResolvedChannel? {
        guard let bundleURL else { return nil }
        let asar = bundleURL.appendingPathComponent("Contents/Resources/app.asar")
        let metadata = AsarEntryReader.packedEntry("package.json", inAsarAt: asar)
            .flatMap { try? JSONDecoder().decode(PackageMetadata.self, from: $0) }
        switch metadata?.freehandUpdateChannel {
        case "preview": return ResolvedChannel(channel: .preview)
        case "stable": return ResolvedChannel(channel: .stable)
        case nil where metadata != nil && (installedVersion == "0.1.0" || installedVersion == "0.1.1"):
            // The first two public preview bundles predate the metadata key.
            return ResolvedChannel(channel: .preview)
        default: return ResolvedChannel(channel: .undetermined)
        }
    }
}
