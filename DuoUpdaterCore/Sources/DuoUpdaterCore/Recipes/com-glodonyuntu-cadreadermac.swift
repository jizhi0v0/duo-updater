import Foundation

enum com_glodonyuntu_cadreadermac {
    private static let bundleID = "com.glodonyuntu.cadreadermac"
    private static let feed = URL(string: "https://cad.everdrawing.com/update/version/info/cadmac")!
    private static let version = #"[0-9]+(?:\.[0-9]+){3}"#
    private static let mac = #""name"\s*:\s*"CadMac"\s*,\s*"url"\s*:\s*"https://yuntu-f\.kuaicad\.com/app/CADReaderMac_"#

    // History: docs/app-audits/com-glodonyuntu-cadreadermac.md#历史与实测
    // The Mac response includes both the complete disk image and HTML notes.
    // Bind the version to the image rather than the version embedded in prose.
    static let set = AppRecipeSet(
        family: "com-glodonyuntu-cadreadermac",
        probes: [
            VendorProbeRecipe(
                bundleID: bundleID, url: feed, mode: .responseBody,
                versionPattern: mac + #"(\#(version))\.dmg"(?=[^{}]*"version"\s*:\s*"\1")"#,
                downloadURL: URL(string: "https://cad.everdrawing.com/"),
                // The fourth component lives only in CFBundleVersion.
                versionIsBuild: true,
                install: VendorInstallSpec(
                    urlSource: .versionTemplate("https://yuntu-f.kuaicad.com/app/CADReaderMac_{version}.dmg"),
                    kind: .dmg)),
        ],
        changelogs: [
            ChangelogRecipe(
                bundleID: bundleID, source: feed,
                entryPattern: mac + #"(?<version>\#(version))\.dmg"[^{}]*?"pageUrl"\s*:\s*"(?<body>(?:[^"\\]|\\.)*)""#,
                itemPatterns: [#"<span\b[^>]*>[0-9]+、(?<item>[^<]+)</span>"#],
                mode: .json,
                headingPattern: #"<br\s*/?>(?<heading>本次更新|最近更新)<br\s*/?>"#),
        ])
}
