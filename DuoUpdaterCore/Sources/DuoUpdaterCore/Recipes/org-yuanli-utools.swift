import Foundation

enum org_yuanli_utools {
    static let bundleID = "org.yuanli.utools"
    private static let downloads = URL(string: "https://www.u-tools.cn/download/")!
    private static let notes = URL(string: "https://www.u-tools.cn/changelog/")!
    private static let version = #"[0-9]+(?:\.[0-9]+){2}"#
    private static let mac = #"https://open\.u-tools\.cn/download/uTools-"#

    // History: docs/app-audits/org-yuanli-utools.md#历史与实测
    // Even 8.0.2 declares an Electron manifest that still offers 7.8.0.
    // The official page lists the Intel link before Apple silicon.
    static let set = AppRecipeSet(
        family: "org-yuanli-utools",
        probes: [
            VendorProbeRecipe(
                bundleID: bundleID, url: downloads, mode: .responseBody,
                versionPattern: #"href="\#(mac)(\#(version))-arm64\.dmg""#,
                downloadURL: downloads, changelogURL: notes,
                install: VendorInstallSpec(
                    urlSource: .bodyPattern(#"href="(\#(mac)\#(version)-arm64\.dmg)""#), kind: .dmg)),
        ],
        changelogs: [
            ChangelogRecipe(
                bundleID: bundleID, source: notes,
                entryPattern: #"<h2\b[^>]*>uTools v?(?<version>\#(version))</h2>\s*<p>发布时间：(?<date>[0-9-]+)</p>(?<body>.*?)(?=<h2\b|</div>)"#,
                itemPatterns: [#"(?:<p>(?!<strong>[^<]+</strong></p>)|<li>)(?<item>.*?)(?:</p>|</li>)"#],
                channel: .stable,
                headingPattern: #"<p><strong>(?<heading>[^<]+)</strong></p>"#),
        ])
}
