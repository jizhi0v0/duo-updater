import Foundation

enum studio_5km_zipic {
    static let set = AppRecipeSet(
        family: "studio-5km-zipic",
        changelogs: [
            // History: docs/app-audits/studio-5km-zipic.md#历史与实测
            ChangelogRecipe(
                bundleID: "studio.5km.zipic",
                source: URL(string: "https://releases.5km.tech/zipic/appcast.xml")!,
                entryPattern: #"<h1>[^<]*?Zipic v?(?<version>[0-9.]+)[^<]*</h1>(?<body>.*?)</body>"#,
                itemPatterns: [#"<li>(?<item>.*?)</li>"#],
                headingPattern: #"<h2>(?<heading>.*?)</h2>"#,
                feedPagePattern: #"^https://releases\.5km\.tech/zipic/Zipic%20[0-9.]+\.(?:en|zh)\.html$"#),
        ])
}
