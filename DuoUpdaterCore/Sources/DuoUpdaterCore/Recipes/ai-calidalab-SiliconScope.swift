import Foundation

enum ai_calidalab_SiliconScope {
    // History: docs/app-audits/ai-calidalab-SiliconScope.md#历史与实测
    // The current release uses paragraphs, not Markdown bullets. Its appcast
    // keeps these separate even when the GitHub parser skips the release.
    static let set = AppRecipeSet(
        family: "ai-calidalab-SiliconScope",
        changelogs: [
            ChangelogRecipe(
                bundleID: "ai.calidalab.SiliconScope",
                source: URL(string: "https://github.com/kennss/SiliconScope/releases/latest/download/appcast.xml")!,
                entryPattern: #"<item>\s*<title>(?<version>[0-9.]+)</title>\s*<pubDate>(?<date>[^<]+)</pubDate>"#
                    + #"(?:(?!</item>).)*?<description>\s*<!\[CDATA\[(?<body>.*?)\]\]>\s*</description>"#,
                itemPatterns: [#"<(p|li)\b[^>]*>(?<item>.*?)</\1>"#],
                channel: .stable),
        ],
        sparkleFeeds: [
            "ai.calidalab.whisplayinfo": URL(string: "https://github.com/kennss/SiliconScope/releases/latest/download/appcast.xml")!,
        ],
        changelogPages: [
            "ai.calidalab.whisplayinfo": URL(string: "https://github.com/kennss/SiliconScope/releases")!,
        ])
}
