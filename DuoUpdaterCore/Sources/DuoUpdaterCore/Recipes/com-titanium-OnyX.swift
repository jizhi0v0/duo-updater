import Foundation

enum com_titanium_OnyX {
    static let bundleID = "com.titanium.OnyX"
    private static let downloads = URL(string: "https://titanium-software.fr/en/onyx.html")!
    private static let history = URL(string: "https://titanium-software.fr/en/onyx_release.html")!
    private static let version = #"[0-9]+(?:\.[0-9]+)+"#

    // History: docs/app-audits/com-titanium-OnyX.md#历史与实测
    static let set = AppRecipeSet(
        family: "com-titanium-OnyX",
        probes: [
            release(for: 15),
            release(for: 26),
            release(for: 27, notes: history),
        ],
        changelogs: [
            // The vendor marks work in progress in the heading.
            ChangelogRecipe(
                bundleID: bundleID, source: history,
                entryPattern: #"<h2>OnyX (?<version>\#(version))</h2>\s*<p>(?<body>.*?)</p>"#,
                itemPatterns: [#"•\s*(?<item>.*?)(?=<br\b|\z)"#],
                minimumAppVersion: "5.1"),
        ])

    private static func release(for major: Int, notes: URL? = nil) -> VendorProbeRecipe {
        let url = "https://www.titanium-software.fr/download/\(major)/OnyX.dmg"
        let heading = #"<h2>OnyX (\#(version)) for macOS [^<\r\n]+ \#(major)</h2>"#
        let matchingDownload = #"href="\#(NSRegularExpression.escapedPattern(for: url))""#
        // The download is a rolling URL, but must be listed under the matching
        // macOS heading. The installer checks the version of the signed bundle.
        return VendorProbeRecipe(
            bundleID: bundleID, url: downloads, mode: .responseBody,
            versionPattern: heading + #"(?:(?!<h[12]\b)[\s\S])*?"# + matchingDownload,
            downloadURL: downloads, changelogURL: notes,
            install: VendorInstallSpec(urlSource: .fixed(URL(string: url)!), kind: .dmg),
            variant: "macos-\(major)",
            hostRequirement: .init(exactSystemMajor: major),
            installedVersionPattern: #"\A\#(version)\z"#)
    }
}
