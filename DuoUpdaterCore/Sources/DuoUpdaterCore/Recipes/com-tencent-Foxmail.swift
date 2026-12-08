import Foundation

enum com_tencent_Foxmail {
    static let bundleID = "com.tencent.Foxmail"
    private static let website = URL(string: "https://www.foxmail.com/mac/")!
    private static let download = URL(string: "https://www.foxmail.com/mac/download")!
    private static let cdn = #"\Ahttps://dl\.foxmail\.com/foxmail/MacFoxmail/Foxmail_for_Mac_"#
    private static let marketing = #"[0-9]+(?:\.[0-9]+){1,2}"#
    private static let query = #"\.dmg\?[^\s#]+\z"#
    private static let article =
        #"<article class="changelog(?: changelog-unfold)?"[^>]*>\s*<h3 class="changelog-title">\s*"#
        + #"<span class="float-left">Foxmail for Mac V(?<version>\#(marketing))"#
        + #"(?:&nbsp;\s*<span[^>]*>\(New\)</span>)?</span>\s*"#
        + #"<span class="changelog-date">(?<date>[0-9]{4}-[0-9]{2}-[0-9]{2})</span>\s*</h3>\s*"#
        + #"<div class="changelog-detail-outer">\s*<ol class="changelog-detail">(?<body>.*?)</ol>"#

    static let set = AppRecipeSet(
        family: "com-tencent-Foxmail",
        probes: [
            // History: docs/app-audits/com-tencent-Foxmail.md#历史与实测
            // The public Mac download redirects to a signed CDN URL containing
            // both bundle versions. A new build can reuse the marketing version.
            VendorProbeRecipe(
                bundleID: bundleID,
                url: download,
                mode: .redirectFilename,
                versionPattern: #"\#(cdn)\#(marketing)\.([0-9]+)\#(query)"#,
                downloadURL: website,
                changelogURL: website,
                versionIsBuild: true,
                displayVersionPattern: #"\#(cdn)(\#(marketing))\.[0-9]+\#(query)"#,
                // Re-enter the public download endpoint at install time for a
                // fresh signed URL. The installer checks both sealed versions.
                install: VendorInstallSpec(urlSource: .redirect(download), kind: .dmg),
                followRedirects: false),
        ],
        changelogs: [
            // The newest-first Mac articles have dated version headings and
            // ordered lists. The extractor keeps the newest entry per version.
            ChangelogRecipe(
                bundleID: bundleID,
                source: website,
                entryPattern: article,
                itemPatterns: [#"<li[^>]*>(?<item>.*?)</li>"#]),
        ])
}
