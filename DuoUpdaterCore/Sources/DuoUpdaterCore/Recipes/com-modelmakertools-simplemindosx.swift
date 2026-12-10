import Foundation

enum com_modelmakertools_simplemindosx {
    static let bundleID = "com.modelmakertools.simplemindosx"
    private static let downloads = URL(string: "https://simplemind.eu/download/full-edition/simplemind-pro-mac/")!
    private static let notes = URL(string: "https://simplemind.eu/support/new-features/mac/")!
    private static let currentDownload =
        #"<h3>Download</h3>\s*<p>SimpleMind Pro for Mac, latest version, full edition for registered customers\.</p>\s*<p><a href=""#
    private static let dmgPrefix = #"https://modelmakertools\.com/simplemind/SM2Mac_[A-Za-z0-9]+/SimpleMindMacOS"#
    private static let versionLabel = #""[^>]*><img\b[^>]*></a></p>\s*<p><b>Version: "#
    private static let version = #"2\.[0-9]+(?:\.[0-9]+)?"#
    private static let dmgFilename = dmgPrefix + #"2[0-9]+b[0-9]+\.dmg"#
    private static let releaseLabel = currentDownload + dmgFilename + versionLabel
    private static let releaseHeading = #"<h[234]>Version "#

    // History: docs/app-audits/com-modelmakertools-simplemindosx.md#历史与实测
    // The full-edition page publishes the marketing version and build beside
    // the current DMG. Compare the dotted bundle build so a repack at the
    // same marketing version still qualifies. Require the link and label
    // to agree on the build before considering the release.
    static let set = AppRecipeSet(
        family: "com-modelmakertools-simplemindosx",
        probes: [
            VendorProbeRecipe(
                bundleID: bundleID,
                url: downloads,
                mode: .responseBody,
                versionPattern: currentDownload
                    + #"(?=[^"]+\#(versionLabel)(2)\.([0-9]+)(?:\.[0-9]+)? b([0-9]+)</b>)"#
                    + dmgPrefix + #"\1\2[0-9]*b\3\.dmg""#,
                downloadURL: downloads,
                changelogURL: notes,
                versionIsBuild: true,
                displayVersionPattern: releaseLabel + #"(\#(version)) b[0-9]+</b>"#,
                minimumSystemVersionPattern: releaseLabel
                    + #"\#(version) b[0-9]+</b><br\s*/?>\s*Requires <b>(?i:macOS) ([0-9]+(?:\.[0-9]+)*)</b>"#,
                install: VendorInstallSpec(
                    urlSource: .bodyPattern(currentDownload + #"(\#(dmgFilename))""#),
                    kind: .dmg),
                installedVersionPattern: #"\A[12]\.[0-9]+(?:\.[0-9]+)*\z"#),
        ],
        changelogs: [
            ChangelogRecipe(
                bundleID: bundleID,
                source: notes,
                entryPattern: releaseHeading + #"(?<version>\#(version))\s+(?:&#8211;|–)\s+Released "#
                    + #"(?<date>[^<]+)</h[234]>(?<body>.*?)(?=\#(releaseHeading)|</div>|\z)"#,
                itemPatterns: [#"<li\b[^>]*>(?<item>.*?)(?=<ul\b|</li>)"#],
                minimumAppVersion: "1",
                belowAppVersion: "3"),
        ])
}
