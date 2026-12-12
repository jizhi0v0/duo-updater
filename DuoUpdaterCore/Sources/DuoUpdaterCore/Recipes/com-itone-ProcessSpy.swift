import Foundation

enum com_itone_ProcessSpy {
    static let set = AppRecipeSet(
        family: "com-itone-ProcessSpy",
        changelogs: [
            // History: docs/app-audits/com-itone-ProcessSpy.md#历史与实测
            ChangelogRecipe(
                bundleID: "com.itone.ProcessSpy",
                source: URL(string: "https://process-spy.app/changelog")!,
                entryPattern: #"<article\b[^>]*>\s*<h2\b[^>]*>\s*Version (?<version>[0-9.]+)\s*</h2>(?<body>.*?)</article>"#,
                itemPatterns: [#"<li>(?<item>.*?)</li>"#]),
        ],
        supersededFeeds: [
            "com.itone.processspy": SparkleFeedCatalog.SupersededFeed(
                declared: URL(string: "https://process-spy.netlify.app/archive/appcast.xml")!,
                live: URL(string: "https://process-spy.app/archive/appcast.xml")!),
        ])
}
