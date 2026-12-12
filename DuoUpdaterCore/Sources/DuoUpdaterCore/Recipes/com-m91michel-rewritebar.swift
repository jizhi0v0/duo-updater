import Foundation

enum com_m91michel_rewritebar {
    static let set = AppRecipeSet(
        family: "com-m91michel-rewritebar",
        changelogs: [
            // History: docs/app-audits/com-m91michel-rewritebar.md#历史与实测
            ChangelogRecipe(
                bundleID: "com.m91michel.rewritebar",
                source: URL(string: "https://rewritebar.com/app/appcast.xml")!,
                entryPattern: #"<item>\s*<title>(?<version>[0-9.]+)</title>\s*<description><!\[CDATA\[(?<body>.*?)\]\]></description>\s*<pubDate>(?<date>[^<]+)</pubDate>"#,
                itemPatterns: [#"<li>(?<item>.*?)</li>"#],
                headingPattern: #"<h3>(?<heading>.*?)</h3>"#),
        ])
}
