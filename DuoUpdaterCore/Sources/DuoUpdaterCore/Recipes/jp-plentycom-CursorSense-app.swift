import Foundation

enum jp_plentycom_CursorSense_app {
    static let bundleID = "jp.plentycom.CursorSense.app"
    private static let downloads = URL(string: "https://plentycom.jp/en/cursorsense/download.php")!
    private static let version = #"[0-9]+(?:\.[0-9]+)+"#

    // History: docs/app-audits/jp-plentycom-CursorSense-app.md#历史与实测
    static let set = AppRecipeSet(
        family: "jp-plentycom-CursorSense-app",
        probes: [
            // Compare the build field, which omits the parenthesized revision.
            VendorProbeRecipe(
                bundleID: bundleID,
                url: downloads,
                mode: .responseBody,
                versionPattern: #"\bVer\s+(\#(version))<br\s*/>\s*<a href='\.\./\.\./ctrl/files_cs/CursorSense\1\.dmg'"#,
                downloadURL: downloads,
                changelogURL: downloads,
                versionIsBuild: true,
                install: VendorInstallSpec(
                    urlSource: .versionTemplate("https://plentycom.jp/ctrl/files_cs/CursorSense{version}.dmg"),
                    kind: .dmg)),
        ],
        changelogs: [
            ChangelogRecipe(
                bundleID: bundleID,
                source: downloads,
                entryPattern: #"<td class='tbl_midashi'>\s*(?<version>\#(version))\s*\((?<date>[^<)]+)\)</td>(?<body>.*?)(?=<tr class='tbl_hd'|</table>)"#,
                itemPatterns: [#"<li\b[^>]*>(?<item>.*?)</li>"#]),
        ])
}
