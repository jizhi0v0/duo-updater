import Foundation

enum com_seafile_seafile_client {
    static let bundleID = "com.seafile.seafile-client"
    private static let downloads = URL(string: "https://www.seafile.com/en/download/")!
    private static let changes = URL(string: "https://plus.seafile.com/wiki/publish/seafile-wiki/ox69/")!
    private static let version = #"[0-9]+(?:\.[0-9]+)+"#
    private static let macDownload =
        #"<h3 class="download-card-title">Client for Mac</h3>\s*</div>\s*<button[^>]*\sdata-download-url="https://sos-ch-dk-2\.exo\.io/seafile-downloads/seafile-client-(\#(version))\.dmg""#

    // History: docs/app-audits/com-seafile-seafile-client.md#历史与实测
    static let set = AppRecipeSet(
        family: "com-seafile-seafile-client",
        probes: [
            VendorProbeRecipe(
                bundleID: bundleID,
                url: downloads,
                mode: .responseBody,
                versionPattern: macDownload,
                downloadURL: downloads,
                changelogURL: changes,
                install: VendorInstallSpec(
                    urlSource: .versionTemplate(
                        "https://sos-ch-dk-2.exo.io/seafile-downloads/seafile-client-{version}.dmg"),
                    kind: .dmg)),
        ],
        changelogs: [
            // The live Wiki publishes Sync Client releases as Slate headers and lists.
            ChangelogRecipe(
                bundleID: bundleID,
                source: changes,
                entryPattern: #"<div class="sdoc-header-content">(?:\s*<span\b[^>]*>)+\s*(?<version>\#(version))\s*(?:</span>\s*)+</div>\s*</div>\s*</div>\s*(?<body><ul\b[^>]*>.*?</ul>)"#,
                itemPatterns: [#"<li\b[^>]*>(?<item>.*?)</li>"#]),
        ])
}
