import Foundation

enum org_hammerspoon_Hammerspoon {
    static let set = AppRecipeSet(
        family: "org-hammerspoon-Hammerspoon",
        changelogs: [
            // History: docs/app-audits/org-hammerspoon-Hammerspoon.md#历史与实测
            // The v1 appcast links to a page with the selected version and,
            // on some pages, earlier versions separated by horizontal rules.
            ChangelogRecipe(
                bundleID: "org.hammerspoon.Hammerspoon",
                source: URL(string: "https://raw.githubusercontent.com/Hammerspoon/hammerspoon/master/appcast.xml")!,
                entryPattern:
                    #"<h2>\s*(?<version>[0-9]+(?:\.[0-9]+)+)\s+-\s+(?<date>[0-9]{1,2}\s+[A-Za-z]+\s+[0-9]{4})\s*</h2>"# +
                    #"(?<body>.*?)(?=<hr\b|</section>)"#,
                itemPatterns: [#"<li\b[^>]*>(?<item>.*?)</li>"#],
                headingPattern: #"<h2\s+id="[^"]+">(?<heading>.*?)</h2>"#,
                feedPagePattern: #"^https://www\.hammerspoon\.org/releasenotes/[0-9]+(?:\.[0-9]+)+\.html$"#),
        ])
}
