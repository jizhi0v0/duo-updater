import Foundation

enum com_macpaw_zh_CleanMyMac4 {
    private static let feed = URL(string: "https://updates.devmate.com/com.macpaw.zh.CleanMyMac4.xml")!

    // History: docs/app-audits/com-macpaw-zh-CleanMyMac4.md#历史与实测
    static let set = AppRecipeSet(
        family: "com-macpaw-zh-CleanMyMac4",
        changelogs: [
            // The build-specific DevMate page includes earlier releases. Feature
            // releases use prose sections and end with a link to the newer product.
            ChangelogRecipe(
                bundleID: "com.macpaw.zh.CleanMyMac4",
                source: feed,
                entryPattern:
                    #"<div class="rn-version"\s*>\s*CleanMyMac (?<version>4\.[0-9]+\.[0-9]+)\s*</div>"# +
                    #"(?<body>.*?)(?=<hr\b|<div class="rn-section [^"]*-footer"|</body>)"#,
                itemPatterns: [#"<div class="rn-(?:list-item|text)">(?<item>.*?)</div>"#],
                headingPattern: #"<div class="rn-(?:list-)?title">(?<heading>.*?)</div>"#,
                feedPagePattern:
                    #"^https://updates\.devmate\.com/releasenotes/[0-9.]+/(?:zh-Hans/)?com\.macpaw\.zh\.CleanMyMac4\.html$"#),
        ],
        sparkleFeeds: [
            "com.macpaw.zh.cleanmymac4": feed,
        ])
}
