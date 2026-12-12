import Foundation

enum org_sveinbjorn_Sloth {
    static let set = AppRecipeSet(
        family: "org-sveinbjorn-Sloth",
        changelogs: [
            // History: docs/app-audits/org-sveinbjorn-Sloth.md#历史与实测
            ChangelogRecipe(
                bundleID: "org.sveinbjorn.Sloth",
                source: URL(string: "https://sveinbjorn.org/files/appcasts/SlothAppcast.xml")!,
                entryPattern: #"<item>\s*<title>Version (?<version>[0-9.]+)</title>\s*<pubDate>(?<date>[^<]+)</pubDate>(?<body>.*?)</item>"#,
                itemPatterns: [#"<li>(?<item>.*?)</li>"#],
                headingPattern: #"<h2>(?<heading>.*?)</h2>"#),
        ],
        supersededFeeds: [
            "org.sveinbjorn.sloth": SparkleFeedCatalog.SupersededFeed(
                declared: URL(string: "http://sveinbjorn.org/files/appcasts/SlothAppcast.xml")!,
                live: URL(string: "https://sveinbjorn.org/files/appcasts/SlothAppcast.xml")!,
                justification: .declaredFeedUsesHTTP),
        ])
}
