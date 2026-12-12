import Foundation

enum de_codingmonkeys_SubEthaEdit_MacFULL {
    static let set = AppRecipeSet(
        family: "de-codingmonkeys-SubEthaEdit-MacFULL",
        changelogs: [
            // History: docs/app-audits/de-codingmonkeys-SubEthaEdit-MacFULL.md#历史与实测
            ChangelogRecipe(
                bundleID: "de.codingmonkeys.SubEthaEdit.MacFULL",
                source: URL(string: "https://subethaedit.net/appcast.xml")!,
                entryPattern: #"<title>SubEthaEdit (?<version>[0-9.]+) Update</title>.*?<body>(?<body>.*?)</body>"#,
                itemPatterns: [#"<li>(?<item>.*?)</li>"#],
                headingPattern: #"<h4>(?<heading>.*?)</h4>"#,
                feedPagePattern: #"^https://subethaedit\.net/Releases/ReleaseNotes-[0-9.]+\.html$"#),
        ],
        sparkleFeeds: [
            "de.codingmonkeys.subethaedit.macfull": URL(string: "https://subethaedit.net/appcast.xml")!,
        ])
}
