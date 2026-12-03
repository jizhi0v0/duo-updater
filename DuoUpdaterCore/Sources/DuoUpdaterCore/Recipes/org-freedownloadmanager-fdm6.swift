import Foundation

enum org_freedownloadmanager_fdm6 {
    static let bundleID = "org.freedownloadmanager.fdm6"
    private static let downloads = URL(string: "https://www.freedownloadmanager.org/download.htm")!
    private static let changes = URL(string: "https://www.freedownloadmanager.org/changelog.htm")!
    private static let dmg = URL(string: "https://files2.freedownloadmanager.org/6/latest/fdm.dmg")!

    // History: docs/app-audits/org-freedownloadmanager-fdm6.md#历史与实测
    static let set = AppRecipeSet(
        family: "org-freedownloadmanager-fdm6",
        probes: [
            // Pin the ARM row. Windows, Intel Mac and older OS packages can
            // remain listed even when the current ARM download is removed.
            VendorProbeRecipe(
                bundleID: bundleID,
                url: downloads,
                mode: .responseBody,
                versionPattern:
                    #"<div class="link-row" id="mac-download-btn-arm">\s*<div>\s*<div class="name">FDM ([0-9]+\.[0-9]+\.[0-9]+) ARM</div>\s*<div class="hint">[^<]*</div>\s*</div>\s*<a href="https://files2\.freedownloadmanager\.org/6/latest/fdm\.dmg""#,
                downloadURL: downloads,
                changelogURL: changes,
                install: VendorInstallSpec(urlSource: .fixed(dmg), kind: .dmg)),
        ],
        changelogs: [
            // The fourth component in the shared history is absent from both
            // bundle version fields. Keep the platform labels on the bullets.
            ChangelogRecipe(
                bundleID: bundleID,
                source: changes,
                entryPattern: #"(?m)^[ \t]*(?<version>[0-9]+\.[0-9]+\.[0-9]+)\.[0-9]+[ \t]+\[(?<date>[^\]\r\n]+)\][^\r\n]*\R(?<body>.*?)(?=^[ \t]*[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+[ \t]+\[|</pre>|\z)"#,
                itemPatterns: [#"(?m)^[ \t]*-[ \t]+(?<item>[^\r\n]+)"#]),
        ])
}
