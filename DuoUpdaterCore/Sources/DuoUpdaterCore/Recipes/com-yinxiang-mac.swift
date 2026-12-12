import Foundation

enum com_yinxiang_mac {
    static let set = AppRecipeSet(
        family: "com-yinxiang-mac",
        changelogs: [
            // The en link in the Mac appcast serves the Chinese version history.
            ChangelogRecipe(
                bundleID: "com.yinxiang.Mac",
                source: URL(string: "https://update.yinxiang.com/public/ENMacSMD/EvernoteMacUpdate.xml")!,
                entryPattern: #"<h3>Version\s+(?<version>[0-9]+(?:\.[0-9]+)+)</h3>(?<body>.*?)(?=<h3>|</body>)"#,
                itemPatterns: [#"<li>(?<item>.*?)</li>"#],
                headingPattern: #"<h4>(?<heading>.*?)</h4>"#,
                feedPagePattern: #"^https://update\.yinxiang\.com/public/ENMacSMD/releaseNotes-(?:en-)?v[0-9]+(?:\.[0-9]+)+\.html$"#),
        ])
}
