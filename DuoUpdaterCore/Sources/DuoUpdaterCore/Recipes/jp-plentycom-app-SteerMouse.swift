import Foundation

enum jp_plentycom_app_SteerMouse {
    static let bundleID = "jp.plentycom.app.SteerMouse"
    private static let downloads = URL(string: "https://www.plentycom.jp/en/steermouse/download.php")!
    private static let version = #"[0-9]+(?:\.[0-9]+)+"#

    // History: docs/app-audits/jp-plentycom-app-SteerMouse.md#历史与实测
    static let set = AppRecipeSet(
        family: "jp-plentycom-app-SteerMouse",
        probes: [
            // The primary button repeats the version in the DMG filename.
            // Compare CFBundleVersion, which omits the parenthesized revision.
            VendorProbeRecipe(
                bundleID: bundleID,
                url: downloads,
                mode: .responseBody,
                versionPattern: #"\bVer\s+(\#(version))<br\s*/>\s*<a href='\.\./\.\./ctrl/files_sm/SteerMouse\1\.dmg'"#,
                downloadURL: downloads,
                changelogURL: downloads,
                versionIsBuild: true,
                install: VendorInstallSpec(
                    urlSource: .versionTemplate("https://plentycom.jp/ctrl/files_sm/SteerMouse{version}.dmg"),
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
