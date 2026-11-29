import Foundation

enum com_gifox_gifox2 {
    static let bundleID = "com.gifox.gifox2"
    private static let appcast = URL(string: "https://gifox.app/sparkle?prereleases=false")!
    static let publicKey = "ETerE7iTMAnI6LQbqIPFslNzz9mJrLxaWU5SSjscYvc="
    private static let history = URL(string: "https://gifox.app/changelog")!

    static func matchesBundleID(_ bundleID: String?) -> Bool {
        bundleID?.lowercased() == self.bundleID
    }

    static func accepts(_ item: SparkleAppcastItem) -> Bool {
        // The signed bundle's build number encodes the major in its first
        // two digits. Validate it independently of the display version.
        item.version?.range(of: #"\A02[0-9]{4}\.[0-9]{2}\z"#, options: .regularExpression) != nil
            && item.shortVersionString?.range(
                of: #"\A2\.[0-9]+\.[0-9]+(?:\+[0-9]+)?\z"#, options: .regularExpression) != nil
    }

    // History: docs/app-audits/com-gifox-gifox2.md#历史与实测
    static let set = AppRecipeSet(
        family: "com-gifox-gifox2",
        changelogs: [
            // The public history has dated sections for individual releases.
            // Skip the system and download controls above each notes block.
            ChangelogRecipe(
                bundleID: bundleID,
                source: history,
                entryPattern: #"<section\b[^>]*\bclass="Releases__ReleaseSection-[^"]+"[^>]*>\s*<div\b[^>]*>\s*<div\b[^>]*>\s*<time\s+dateTime="(?<date>\d{4}-\d{2}-\d{2})"[^>]*>[^<]*</time>\s*<h2\s+id="version-(?<version>2\.[0-9]+\.[0-9]+)"[^>]*>"#
                    + #"(?:(?!</section>)<[^>]*>|[^<]++)*?"#
                    + #"<div\b[^>]*\bclass="Releases__ReleaseNotes-[^"]+"[^>]*>(?<body>.*?)</section>"#,
                itemPatterns: [#"<li\b[^>]*>(?<item>.*?)</li>"#],
                headingPattern: #"<h[23]\b[^>]*>(?<heading>.*?)</h[23]>"#),
        ],
        sparkleFeeds: [
            // Gifox 2 assembles its update URL at runtime.
            bundleID: appcast,
        ])
}
