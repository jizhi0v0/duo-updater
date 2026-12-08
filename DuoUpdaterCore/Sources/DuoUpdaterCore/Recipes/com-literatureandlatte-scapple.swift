import Foundation

enum com_literatureandlatte_scapple {
    static let set = AppRecipeSet(
        family: "com-literatureandlatte-scapple",
        changelogs: [
            // History: docs/app-audits/com-literatureandlatte-scapple.md#历史与实测
            // The bundle's Sparkle feed supplies versions and ZIPs. The macOS
            // release history groups the external notes into one accordion per version.
            // Keep prose and nested fixes. The download button is a separate paragraph.
            ChangelogRecipe(
                bundleID: "com.literatureandlatte.scapple",
                source: URL(string: "https://www.literatureandlatte.com/scapple/release-notes?os=macOS")!,
                entryPattern:
                    #"<h3 class="accordion-title with-date">\s*Scapple\s+(?<version>[0-9]+(?:\.[0-9]+)+)\s*"# +
                    #"<div class="accordion-date">(?<date>[^<]+)</div>\s*</h3>\s*"# +
                    #"<div class="accordion-content">\s*<div class="accordion-content-padding">(?<body>.*?)</div>\s*</div>"#,
                itemPatterns: [
                    #"(?:<li\b[^>]*>|<p\b[^>]*>(?!\s*<a class="download-icon-text"))"# +
                    #"(?<item>.*?)(?=<li[\s>]|</li>|<[uo]l[\s>]|</p>)"#,
                ],
                headingPattern: #"<h[4-6]\b[^>]*>(?<heading>.*?)</h[4-6]>"#),
        ])
}
