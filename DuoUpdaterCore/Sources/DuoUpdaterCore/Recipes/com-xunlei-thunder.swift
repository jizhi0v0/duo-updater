import Foundation

enum com_xunlei_thunder {
    private static let bundleID = "com.xunlei.Thunder"
    private static let version = #"[0-9]+(?:\.[0-9]+)+"#

    static let set = AppRecipeSet(
        family: "com-xunlei-thunder",
        changelogs: [
            // History: docs/app-audits/com-xunlei-thunder.md#历史与实测
            // The appcast carries only the current release. The vendor's
            // search feed includes release posts that its Mac category can miss.
            ChangelogRecipe(
                bundleID: bundleID,
                source: URL(string: "https://yangtai.xunlei.com/?s=Mac%E8%BF%85%E9%9B%B7&feed=rss2")!,
                entryPattern: #"<item>\s*<title>【Mac迅雷\s+V(?<version>\#(version))】[^<]*</title>"#
                    + #"(?:(?!</item>).)*?<pubDate>(?<date>[^<]+)</pubDate>"#
                    + #"(?:(?!</item>).)*?<content:encoded><!\[CDATA\[(?:(?!\]\]>).)*?<p>\s*更新内容[：:]\s*</p>(?<body>.*?)\]\]></content:encoded>"#,
                itemPatterns: [#"<p\b[^>]*>(?<item>.*?)</p>"#]),
        ],
        sparkleFeeds: [
            // The desktop app configures Sparkle in code. Its public stable
            // appcast points to the signed universal DMG from the download page.
            bundleID.lowercased(): URL(string: "https://down.sandai.net/mac/thunder/appcast.xml")!,
        ])
}
