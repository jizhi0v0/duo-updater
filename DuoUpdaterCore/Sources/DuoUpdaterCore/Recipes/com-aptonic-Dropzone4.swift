import Foundation

enum com_aptonic_Dropzone4 {
    static let set = AppRecipeSet(
        family: "com-aptonic-Dropzone4",
        // History: docs/app-audits/com-aptonic-Dropzone4.md#历史与实测
        // Separate paid majors publish the same format on distinct feed paths.
        changelogs: [4, 5].map { major in
            ChangelogRecipe(
                bundleID: "com.aptonic.Dropzone\(major)",
                source: URL(string: "https://updates.aptonic.com/dz\(major)/updates.xml")!,
                entryPattern: #"<h2>New in Dropzone (?<version>\#(major)\.[0-9.]+)</h2>(?<body>.*?)</body>"#,
                itemPatterns: [#"<li>(?<item>.*?)</li>"#],
                feedPagePattern: #"^https://updates\.aptonic\.com/dz\#(major)/releasenotes/\#(major)\.[0-9.]+\.html$"#)
        })
}
