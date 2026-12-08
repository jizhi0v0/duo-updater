import Foundation

enum com_hogbaysoftware_TaskPaper3_direct {
    private static let bundleID = "com.hogbaysoftware.TaskPaper3.direct"
    private static let releases = URL(string: "https://www.hogbaysoftware.com/taskpaper/releases/")!
    static let appcast = releases.appendingPathComponent("index.xml")
    private static let history = releases.appendingPathComponent("history/")
    private static let version = #"3(?:\.[0-9]+)*"#
    private static let sectionTitle = #"(?:App|Sidebar|Searchbar|Palettes|Tabs/Windows|Stylesheets|Other|Scripting API|[^<>]+:)"#
    private static let sectionList = #"\s*</p>\s*<[ou]l\b"#
    // Keep the native appcast's notes for the copies that declare it. The
    // current Preview uses a plain marketing version and tags its feed item.
    static func usesNativeAppcast(_ app: InstalledApp) -> Bool {
        app.recipeBundleID == bundleID && app.sparkleFeedURL == appcast
    }

    private static let stableItem = #"(?s)<item>(?:(?!<sparkle:channel\b|</item>).)*?<sparkle:shortVersionString>"#
    private static let enclosure = #"</sparkle:shortVersionString>(?:(?!<sparkle:channel\b|</item>).)*?<enclosure url=""#
    private static let dmg = #"https://www\.hogbaysoftware\.com/taskpaper/releases/[0-9]+\.dmg"#
    private static let itemEnd = #""(?:(?!<sparkle:channel\b|</item>).)*</item>"#

    // History: docs/app-audits/com-hogbaysoftware-TaskPaper3-direct.md#历史与实测
    static let set = AppRecipeSet(
        family: "com-hogbaysoftware-TaskPaper3-direct",
        probes: [
            // Older official copies lack SUFeedURL. Read the same appcast the
            // new copies use, taking the version and enclosure from one untagged item.
            VendorProbeRecipe(
                bundleID: bundleID,
                url: appcast,
                mode: .responseBody,
                versionPattern: stableItem + "(\(version))" + enclosure + dmg + itemEnd,
                downloadURL: releases,
                changelogURL: releases,
                install: VendorInstallSpec(
                    urlSource: .bodyPattern(
                        stableItem + version + enclosure + "(\(dmg))" + itemEnd),
                    kind: .dmg),
                installedVersionPattern: #"\A\#(version)\z"#),
        ],
        changelogs: [
            ChangelogRecipe(
                bundleID: bundleID,
                source: releases,
                entryPattern: #"<a class="releaselist-download" href="[0-9]+\.dmg" download="TaskPaper-(?<version>\#(version))-[0-9]+\.dmg"[^>]*>[^<]*</a>"#
                    + #"\s*<time\b[^>]*>(?<date>[^<]+)</time>(?<body>.*?)(?=<li class="releaselist-item"|</main>)"#,
                itemPatterns: [#"<li\b[^>]*>(?<item>.*?)</li>"#],
                excludedChannels: [.preview]),
            // The vendor moved notes through 3.9.3 to a separate archive.
            ChangelogRecipe(
                bundleID: bundleID,
                source: history,
                entryPattern: #"<h2>TaskPaper (?<version>\#(version))</h2>\s*<p><em>(?<date>[^<]+)</em>.*?</p>"#
                    + #"(?<body>.*?)(?=<h2\b|</main>)"#,
                itemPatterns: [
                    #"(?<item><li\b[^>]*>.*?</li>|<p\b[^>]*>(?!\s*\#(sectionTitle)\#(sectionList)).*?</p>)"#,
                ],
                excludedChannels: [.preview],
                headingPattern: #"<p\b[^>]*>\s*(?<heading>\#(sectionTitle))\#(sectionList)"#,
                belowAppVersion: "3.9.4"),
        ])
}
