import Foundation

enum com_eusoft_ting_en {
    // History: docs/app-audits/com-eusoft-ting-en.md#历史与实测
    static let set = AppRecipeSet(
        family: "com-eusoft-ting-en",
        changelogs: [
            ChangelogRecipe(
                bundleID: "com.eusoft.ting.en",
                source: URL(string: "https://static.frdic.com/pkg/ting_en/latest-mac.yml")!,
                entryPattern: #"(?m)^version: (?<version>[0-9.]+)\s.*?^releaseNotes: \|-?\r?\n"#
                    + #"(?<body>.*?)^releaseDate: '(?<date>[0-9-]+)T"#,
                itemPatterns: [#"(?m)^ +-[ \t]+(?<item>[^\r\n]+)"#],
                headingPattern: #"(?m)^ +(?:### )?(?<heading>近期更新|改进)\r?$"#),
        ])
}
