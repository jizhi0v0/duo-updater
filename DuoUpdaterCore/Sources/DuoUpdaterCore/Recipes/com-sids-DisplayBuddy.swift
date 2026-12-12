import Foundation

enum com_sids_DisplayBuddy {
    static let set = AppRecipeSet(
        family: "com-sids-DisplayBuddy",
        changelogs: [
            // History: docs/app-audits/com-sids-DisplayBuddy.md#历史与实测
            ChangelogRecipe(
                bundleID: "com.sids.DisplayBuddy",
                source: URL(string: "https://displaybuddy.app/release-notes")!,
                entryPattern: #"<h2>(?<version>[0-9.]+)[^<]*</h2>\s*<p><em>Released on (?<date>[^<]+)</em></p>(?<body>.*?)(?=<h2>|</div>)"#,
                itemPatterns: [#"<li>(?<item>.*?)</li>"#],
                headingPattern: #"<h4>(?<heading>.*?)</h4>"#),
        ])
}
