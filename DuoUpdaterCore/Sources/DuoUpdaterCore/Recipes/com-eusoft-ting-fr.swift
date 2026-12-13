import Foundation

enum com_eusoft_ting_fr {
    // History: docs/app-audits/com-eusoft-ting-fr.md#历史与实测
    // The archive is resolved by the app's Electron feed. Its multiline
    // releaseNotes also carry an undated recap under a separate heading.
    static let set = AppRecipeSet(
        family: "com-eusoft-ting-fr",
        changelogs: [
            ChangelogRecipe(
                bundleID: "com.eusoft.ting.fr",
                source: URL(string: "https://static.frdic.com/pkg/ting_fr/latest-mac.yml")!,
                entryPattern: #"(?m)^version: (?<version>[0-9.]+)\s.*?^releaseNotes: \|-?\r?\n"#
                    + #"(?<body>.*?)^releaseDate: '(?<date>[0-9-]+)T"#,
                itemPatterns: [#"(?m)^ +-[ \t]+(?<item>[^\r\n]+)"#],
                headingPattern: #"(?m)^ +(?:### )?(?<heading>近期更新|改进)\r?$"#),
        ])
}
