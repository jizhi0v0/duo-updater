import Foundation

enum com_literatureandlatte_scapple {
    static let set = AppRecipeSet(
        family: "com-literatureandlatte-scapple",
        changelogs: [
            // History: docs/app-audits/com-literatureandlatte-scapple.md#历史与实测
            // Sparkle links a standalone page for the selected release. Its header
            // supplies the version and date, with the prose and grouped fixes below.
            ChangelogRecipe(
                bundleID: "com.literatureandlatte.scapple",
                source: URL(string: "https://www.literatureandlatte.com/updates/mac-scapple/scapple.xml")!,
                entryPattern:
                    #"<header id="title-block-header">\s*<h1 class="title">Scapple for macOS</h1>\s*"# +
                    #"<p class="subtitle">Version\s+(?<version>[0-9]+(?:\.[0-9]+)+)</p>\s*"# +
                    #"<p class="author">[^<]*</p>\s*<p class="date">(?<date>[^<]+)</p>\s*</header>(?<body>.*?)</body>"#,
                itemPatterns: [#"(?:<li\b[^>]*>|<p\b[^>]*>)(?<item>.*?)(?=<li[\s>]|</li>|<[uo]l[\s>]|</p>)"#],
                maxEntries: 1,
                headingPattern: #"<h[2-6]\b[^>]*>(?<heading>.*?)</h[2-6]>"#,
                feedPagePattern:
                    #"^https://www\.literatureandlatte\.com/(?:updates/mac-scapple/notes|downloads/scapple)/[0-9]+(?:_[0-9]+)+\.html$"#),
        ],
        supersededFeeds: [
            "com.literatureandlatte.scapple": SparkleFeedCatalog.SupersededFeed(
                declared: URL(string: "http://www.literatureandlatte.com/downloads/scapple/scapple.xml")!,
                live: URL(string: "https://www.literatureandlatte.com/downloads/scapple/scapple.xml")!,
                justification: .declaredFeedUsesHTTP),
        ])
}
