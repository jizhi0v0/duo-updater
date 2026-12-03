import Foundation

enum com_dejal_timeout {
    static let bundleID = "com.dejal.timeout"
    // The app requests the general direct edition and supplies its installed build.
    // The last pre-Tahoe build requests the full general-release enclosure.
    private static let feed = URL(string:
        "https://www.dejal.com/appcast/?prod=timeout&ed=direct&from=2073&rel=gen")!
    private static let downloads = URL(string: "https://www.dejal.com/timeout/")!
    private static let changes = URL(string: "https://www.dejal.com/timeout/release/?to=1002&rel=gen")!
    private static let version = #"[0-9]+(?:\.[0-9]+)+"#
    private static let enclosure = #"<enclosure\s+url="https?://www\.dejal\.com/download/\?[^"]+""#
    private static let currentVersion = enclosure + #"[^>]*\ssparkle:shortVersionString="(\#(version))""#
    private static let legacyVersion = #"(2(?:\.[0-9]+)+)</div>"#
    private static let generalRelease = #"<div class="release-version">Time Out "#

    // History: docs/app-audits/com-dejal-timeout.md#历史与实测
    static let set = AppRecipeSet(
        family: "com-dejal-timeout",
        probes: [
            // The appcast enclosure is HTTP. Use Dejal's HTTPS versioned ZIP
            // for the same marketing version, and compare the declared build.
            VendorProbeRecipe(
                bundleID: bundleID,
                url: feed,
                mode: .responseBody,
                versionPattern: enclosure + #"[^>]*\ssparkle:version="([0-9]+)""#,
                downloadURL: downloads,
                changelogURL: changes,
                versionIsBuild: true,
                displayVersionPattern: currentVersion,
                minimumSystemVersionPattern: #"<sparkle:minimumSystemVersion>\s*(\#(version))\s*</sparkle:minimumSystemVersion>"#,
                entryStartPattern: #"<item\b"#,
                install: VendorInstallSpec(
                    urlSource: .bodyTemplate(
                        "https://www.dejal.com/download/timeout-{0}.zip",
                        fields: [currentVersion]),
                    kind: .zip),
                variant: "current",
                hostRequirement: .init(minimumSystemVersion: "26.0")),
            // Dejal's last line before the Tahoe minimum is the 2.x line.
            VendorProbeRecipe(
                bundleID: bundleID,
                url: changes,
                mode: .responseBody,
                versionPattern: generalRelease
                    + #"2(?:\.[0-9]+)+</div>\s*<div class="release-date">\(Release ([0-9]+)\): released "#,
                downloadURL: downloads,
                changelogURL: changes,
                versionIsBuild: true,
                displayVersionPattern: generalRelease + legacyVersion,
                entryStartPattern: generalRelease,
                install: VendorInstallSpec(
                    urlSource: .bodyTemplate(
                        "https://www.dejal.com/download/timeout-{0}.zip",
                        fields: [generalRelease + legacyVersion]),
                    kind: .zip),
                variant: "legacy",
                installedVersionPattern: #"\A[12](?:\.[0-9]+)+\z"#),
        ],
        changelogs: [
            ChangelogRecipe(
                bundleID: bundleID,
                source: changes,
                entryPattern: generalRelease + #"(?<version>\#(version))</div>\s*<div class="release-date">\(Release [0-9]+\): released (?<date>[0-9]{4}-[0-9]{2}-[0-9]{2})[^<]*</div>(?<body>.*?)(?=<div class="release-version"|</main>|</body>|\z)"#,
                itemPatterns: [#"<li\b[^>]*>(?<item>.*?)</li>"#],
                headingPattern: #"<h4\b[^>]*>(?<heading>.*?)</h4>"#),
        ])
}
