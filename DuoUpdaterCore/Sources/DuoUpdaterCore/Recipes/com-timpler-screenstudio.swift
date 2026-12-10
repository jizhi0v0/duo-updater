import Foundation

enum com_timpler_screenstudio {
    static let bundleID = "com.timpler.screenstudio"
    private static let stablePage = URL(string: "https://screen.studio/download")!
    private static let betaPage = URL(string: "https://screen.studio/native")!
    private static let stableNotes = URL(string: "https://screen.studio/changelog")!
    private static let build = #"[0-9]+(?:\.[0-9]+){2}-[0-9]+"#
    private static let stableRoot = #"https://screenstudioassets\.com/releases/"#
    private static let betaRoot = #"https://screenstudioassets\.com/native/releases/"#
    private static let stableDMG = #"href="\#(stableRoot)(?<version>\#(build))/Screen%20Studio%20"#
    private static let betaDMG = #"href="\#(betaRoot)(?<version>\#(build))/Screen%20Studio%20Beta%20"#
    private static let stableSuffix = #"%20Apple%20Silicon\.dmg" download"#
    private static let betaSuffix = #"\.dmg" download"#

    // History: docs/app-audits/com-timpler-screenstudio.md#历史与实测
    // The vendor download buttons use separate CDN paths and bundle names.
    // Derive each version from the same visible link that supplies its DMG.
    static let set = AppRecipeSet(
        family: "com-timpler-screenstudio",
        probes: [
            VendorProbeRecipe(
                bundleID: bundleID, url: stablePage, mode: .responseBody,
                versionPattern: stableDMG + #"\k<version>"# + stableSuffix,
                downloadURL: stablePage, changelogURL: stableNotes,
                install: VendorInstallSpec(
                    urlSource: .versionTemplate("https://screenstudioassets.com/releases/{version}/Screen%20Studio%20{version}%20Apple%20Silicon.dmg"),
                    kind: .dmg)),
            VendorProbeRecipe(
                bundleID: bundleID, url: betaPage, mode: .responseBody,
                versionPattern: betaDMG + #"\k<version>"# + betaSuffix,
                downloadURL: betaPage,
                install: VendorInstallSpec(
                    urlSource: .versionTemplate("https://screenstudioassets.com/native/releases/{version}/Screen%20Studio%20Beta%20{version}.dmg"),
                    kind: .dmg),
                channel: .beta,
                hostRequirement: VendorHostRequirement(minimumSystemVersion: "27.0", architectures: [.arm64])),
        ],
        changelogs: [
            ChangelogRecipe(
                bundleID: bundleID, source: stableNotes,
                entryPattern: #"<article\b[^>]*><header\b[^>]*><h2\b[^>]*>(?<version>[0-9]+(?:\.[0-9]+){2})</h2><p\b[^>]*><span>(?<date>[^<]+)</span>.*?</header>(?<body>.*?)</article>"#,
                itemPatterns: [#"<li\b[^>]*>(?<item>.*?)</li>"#, #"<p\b[^>]*>(?<item>.*?)</p>"#],
                channel: .stable, excludedChannels: [.beta]),
        ],
        channelProofs: [
            ChannelProofKey(bundleID, .beta): .artifact(#"/native/releases/[^/]+/Screen%20Studio%20Beta%20"#),
        ])
}
