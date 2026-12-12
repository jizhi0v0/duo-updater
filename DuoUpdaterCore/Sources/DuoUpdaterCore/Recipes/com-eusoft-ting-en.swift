import Foundation

enum com_eusoft_ting_en {
    static let bundleID = "com.eusoft.ting.en"

    // The CDN returned November's ZIP for the December manifest's v= URL.
    // Keep the vendor query and checksum, and use a stable cache key per release.
    static func archiveURL(_ url: URL, version: String) -> URL {
        guard url.host == "static.frdic.com", url.path == "/pkg/ting_en/ting_en.zip" else { return url }
        return url.appending(queryItems: [URLQueryItem(name: "noCache", value: version)])
    }

    // History: docs/app-audits/com-eusoft-ting-en.md#历史与实测
    static let set = AppRecipeSet(
        family: "com-eusoft-ting-en",
        changelogs: [
            ChangelogRecipe(
                bundleID: bundleID,
                source: URL(string: "https://static.frdic.com/pkg/ting_en/latest-mac.yml")!,
                entryPattern: #"(?m)^version: (?<version>[0-9.]+)\s.*?^releaseNotes: \|-?\r?\n"#
                    + #"(?<body>.*?)^releaseDate: '(?<date>[0-9-]+)T"#,
                itemPatterns: [#"(?m)^ +-[ \t]+(?<item>[^\r\n]+)"#],
                headingPattern: #"(?m)^ +(?:### )?(?<heading>近期更新|改进)\r?$"#),
        ])
}
