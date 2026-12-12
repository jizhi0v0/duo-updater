import Foundation

enum com_caye_macosdockcc_v2 {
    static let set = AppRecipeSet(
        family: "com-caye-macosdockcc-v2",
        changelogs: [
            // History: docs/app-audits/com-caye-macosdockcc-v2.md#历史与实测
            ChangelogRecipe(
                bundleID: "com.caye.macosdockcc.v2",
                source: URL(string: "https://tungstenedge.app/appcast.xml")!,
                entryPattern: #"<h1>[^<]*?(?<version>[0-9]+\.[0-9]+\.[0-9]+)[^<]*</h1>(?<body>.*?)</body>"#,
                itemPatterns: [#"<li>(?<item>.*?)</li>"#],
                feedPagePattern: #"^https://tungstenedge\.app/release-notes/Tungsten-Edge-[0-9.]+\.[A-Za-z0-9-]+\.html$"#),
        ])
}
