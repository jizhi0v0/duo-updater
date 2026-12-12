import Foundation

enum com_mowglii_ItsycalApp {
    static let set = AppRecipeSet(
        family: "com-mowglii-ItsycalApp",
        changelogs: [
            // History: docs/app-audits/com-mowglii-ItsycalApp.md#历史与实测
            // The feed points macOS 15–26 and macOS 27 to different release histories.
            ChangelogRecipe(
                bundleID: "com.mowglii.ItsycalApp",
                source: URL(string: "https://s3.amazonaws.com/itsycal/itsycal.xml")!,
                entryPattern: #"<!--\s*(?<date>[0-9-]+)\s*-->\s*<h4\b[^>]*>Itsycal (?<version>[0-9.]+)</h4>(?<body>.*?)(?=<!--|<h4\b|\z)"#,
                itemPatterns: [#"<li>(?<item>.*?)</li>"#],
                feedPagePattern: #"^https://itsycal\.s3\.amazonaws\.com/releasenotes(?:-macos11)?\.html$"#),
        ],
        supersededFeeds: [
            // The early Apple Silicon feed offers 0.15.5 but links to macOS 27 notes.
            // That release itself declares the OS-aware feed below.
            "com.mowglii.itsycalapp": SparkleFeedCatalog.SupersededFeed(
                declared: URL(string: "https://s3.amazonaws.com/itsycal/itsycal-apple-silicon.xml")!,
                live: URL(string: "https://s3.amazonaws.com/itsycal/itsycal.xml")!),
        ])
}
