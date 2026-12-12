import Foundation

enum com_eusoft_ting_en {
    private static let manifest = "https://static.frdic.com/pkg/ting_en/latest-mac.yml"

    // History: docs/app-audits/com-eusoft-ting-en.md#历史与实测
    // A bare URL served a stale release. Key the request by the checked version
    // and label the notes with the version actually returned by the manifest.
    static let set = AppRecipeSet(
        family: "com-eusoft-ting-en",
        changelogs: [
            ChangelogRecipe(
                bundleID: "com.eusoft.ting.en",
                source: URL(string: manifest)!,
                entryPattern: #"(?m)^version: (?<version>[0-9.]+)\s.*?^releaseNotes: \|-?\r?\n"#
                    + #"(?<body>.*?)^releaseDate: '(?<date>[0-9-]+)T"#,
                itemPatterns: [#"(?m)^ +-[ \t]+(?<item>[^\r\n]+)"#],
                sourceTemplate: manifest + "?noCache={version}",
                headingPattern: #"(?m)^ +(?<heading>近期更新|### [^\r\n]+)\r?$"#),
        ])
}
