import Foundation

enum com_peacockmedia_integrity {
    static let bundleID = "com.peacockmedia.integrity"
    private static let downloads = URL(string: "https://peacockmedia.software/mac/integrity/free.html")!
    private static let dmg = URL(string: "https://peacockmedia.software/mac/integrity/integrity.dmg")!
    private static let history = URL(string: "https://peacockmedia.software/mac/integrity/version_history.html")!

    // History: docs/app-audits/com-peacockmedia-integrity.md#历史与实测
    static let set = AppRecipeSet(
        family: "com-peacockmedia-integrity",
        probes: [
            // Only the free edition's structured metadata names the rolling
            // download. The same page also lists older compatibility DMGs.
            VendorProbeRecipe(
                bundleID: bundleID,
                url: downloads,
                mode: .responseBody,
                versionPattern:
                    #"<script\s+type="application/ld\+json"[^>]*>\s*\{[^{}<]*"@type"\s*:\s*"SoftwareApplication"\s*,\s*"name"\s*:\s*"Integrity"\s*,"#
                    + #"[^{}<]*"downloadUrl"\s*:\s*"https://peacockmedia\.software/mac/integrity/integrity\.dmg"\s*,"#
                    + #"[^{}<]*"softwareVersion"\s*:\s*"([0-9]+\.[0-9]+\.[0-9]+)""#,
                downloadURL: downloads,
                changelogURL: history,
                install: VendorInstallSpec(urlSource: .fixed(dmg), kind: .dmg)),
        ],
        changelogs: [
            // The history is shared with Plus and Pro. An edition qualifier
            // in the heading marks an edition-only release, not a free release.
            ChangelogRecipe(
                bundleID: bundleID,
                source: history,
                entryPattern: #"<h3\b[^>]*>\s*v?(?<version>[0-9]+\.[0-9]+\.[0-9]+)\s+(?<date>[A-Za-z]+\s+[0-9]{4})\s*</h3>(?<body>.*?)(?=<h[1-3]\b|</main>|\z)"#,
                itemPatterns: [#"<li\b[^>]*>(?<item>.*?)</li>"#]),
        ])
}
