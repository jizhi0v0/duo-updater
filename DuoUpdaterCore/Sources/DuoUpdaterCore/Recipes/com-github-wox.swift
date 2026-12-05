import Foundation

enum com_github_wox {
    static let bundleID = "com.github.wox"
    private static let releases = URL(string: "https://github.com/Wox-launcher/Wox/releases")!
    private static let notes = URL(string: "https://api.github.com/repos/Wox-launcher/Wox/releases?per_page=20")!
    private static let stableVersion = #"[0-9]+(?:\.[0-9]+)+"#
    private static let betaVersion = #"\#(stableVersion)(?:-beta\.[0-9]+)?"#
    private static let base = "https://raw.githubusercontent.com/Wox-launcher/Wox/master/"
    private static let installer = VendorInstallSpec(
        urlSource: .versionTemplate(
            "https://github.com/Wox-launcher/Wox/releases/download/v{version}/wox-mac-arm64.dmg"),
        kind: .dmg)

    // History: docs/app-audits/com-github-wox.md#历史与实测
    static let set = AppRecipeSet(
        family: "com-github-wox",
        probes: [
            probe(.stable, manifest: "updater.json", version: stableVersion),
            // Wox advances its beta manifest to stable when a beta is promoted.
            probe(.beta, manifest: "updater.beta.json", version: betaVersion),
        ],
        changelogs: [
            ChangelogRecipe(
                bundleID: bundleID, source: notes, mode: .json, channel: .stable,
                structuredFormat: .gitHubReleases, tagPattern: #"^v(\#(stableVersion))$"#),
            ChangelogRecipe(
                bundleID: bundleID, source: notes, mode: .json, channel: .beta,
                includesPromotedStable: true, structuredFormat: .gitHubReleases,
                tagPattern: #"^v(\#(betaVersion))$"#),
        ],
        channelProofs: [
            ChannelProofKey(bundleID, .beta): .recipeAnchor(#"updater\.beta\.json$"#, in: ["url"]),
        ],
        oneClickGates: [
            OneClickGate(
                bundleID: bundleID, requirement: .woxDataOutsideBundle,
                reason: WoxChannel.dataProtectionReason),
        ])

    private static func probe(_ channel: ReleaseChannel, manifest: String, version: String) -> VendorProbeRecipe {
        VendorProbeRecipe(
            bundleID: bundleID, url: URL(string: base + manifest)!, mode: .responseBody,
            versionPattern: #""Version"\s*:\s*"(\#(version))""#,
            downloadURL: releases, install: installer, channel: channel)
    }
}
