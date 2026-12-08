import Foundation

enum com_syntevo_smartgit {
    static let bundleID = "com.syntevo.smartgit"
    private static let downloads = URL(string: "https://www.smartgit.dev/download/")!
    private static let history = URL(string: "https://www.smartgit.dev/changelogs/changelog-26.2.txt")!
    private static let release = #"26\.2\.[0-9]{3}"#
    private static let installedRelease = #"\A26\.2\.(?:02[7-9]|0[3-9][0-9]|[1-9][0-9]{2})\z"#
    private static let artifact = #"https://download\.smartgit\.dev/smartgit/smartgit-26_2_[0-9]{3}-macos-arm64\.dmg"#
    private static let card = #"<li class="list-group-item download-artifact-item">"#
    private static let shaLabel = #"(?:(?!</li>)[\s\S])*?<span class=download-artifact-detail-label>SHA-256</span><div class=download-artifact-detail-value><code class=download-artifact-detail-code>"#
    private static let digest = #"[0-9a-fA-F]{64}"#

    private static func link(href: String, version: String) -> String {
        #"<a href=\#(href) data-release-series=26\.2 data-release-version=\#(version) data-download-os=macos"#
    }

    // History: docs/app-audits/com-syntevo-smartgit.md#历史与实测
    static let set = AppRecipeSet(
        family: "com-syntevo-smartgit",
        probes: [
            // 26.2.027 is the start of the 26.2 GA series. The download page
            // and the installed copy must both be on that licensed series.
            VendorProbeRecipe(
                bundleID: bundleID, url: downloads, mode: .responseBody,
                versionPattern: link(href: artifact, version: "(\(release))"),
                downloadURL: downloads, changelogURL: history,
                entryStartPattern: card,
                install: VendorInstallSpec(
                    urlSource: .bodyPattern(
                        link(href: "(\(artifact))", version: release) + shaLabel + digest + "</code>"),
                    kind: .dmg,
                    checksumPattern: link(href: artifact, version: release) + shaLabel + "(\(digest))</code>",
                    checksumFormat: .sha256Hex),
                installedVersionPattern: installedRelease),
        ],
        changelogs: [
            ChangelogRecipe(
                bundleID: bundleID, source: history,
                entryPattern:
                    #"(?m)^# SmartGit (?<version>\#(release))(?: GA)? \((?<date>[0-9]{4}-[0-9]{2}-[0-9]{2})\)[ \t]*\r?\n(?<body>.*?)(?=^# SmartGit |\z)"#,
                itemPatterns: [#"(?m)^[ \t]*-[ \t]+(?<item>[^\r\n]+)"#],
                markdownSource: true,
                headingPattern: #"(?m)^##[ \t]+(?<heading>[^\r\n]+)"#,
                minimumAppVersion: "26.2.027", belowAppVersion: "26.3"),
        ],
        oneClickGates: [
            OneClickGate(
                bundleID: bundleID,
                requirement: .vendorBundleExecutable(path: "Contents/Resources/git/bin/git"),
                reason: "this copy does not bundle Git; download the matching SmartGit edition from the vendor"),
        ])
}
