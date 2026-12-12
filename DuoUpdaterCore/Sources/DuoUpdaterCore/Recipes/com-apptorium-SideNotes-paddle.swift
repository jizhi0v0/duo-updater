import Foundation

enum com_apptorium_SideNotes_paddle {
    static let set = AppRecipeSet(
        family: "com-apptorium-SideNotes-paddle",
        changelogs: [
            // History: docs/app-audits/com-apptorium-SideNotes-paddle.md#历史与实测
            // The public history cards only summarize each release. The appcast
            // includes the detailed list and its headings alongside the summary.
            ChangelogRecipe(
                bundleID: "com.apptorium.SideNotes-paddle",
                source: URL(string: "https://www.apptorium.com/updates/sidenotes")!,
                entryPattern: #"<item>\s*<title>(?<version>[0-9.]+)</title>[^<]*<sparkle:minimumSystemVersion>[^<]+</sparkle:minimumSystemVersion>\s*<description><!\[CDATA\[(?<body>.*?)\]\]></description>\s*<pubDate>(?<date>[^<]+)</pubDate>"#,
                itemPatterns: [#"<li>(?<item>.*?)</li>"#],
                headingPattern: #"<h2>(?<heading>.*?)</h2>"#),
        ])
}
