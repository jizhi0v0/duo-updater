import Foundation

enum com_chabomakers_Antinote {
    static let bundleID = "com.chabomakers.Antinote"

    static let set = AppRecipeSet(
        family: "com-chabomakers-Antinote",
        changelogs: [
            notes(channel: .stable, path: "appcast.xml"),
            notes(channel: .beta, path: "beta/appcast.xml"),
        ])

    // Both editions embed the stable feed URL. Their full versions distinguish
    // the beta notes even when update detection reports stable for a beta build.
    static func needsBetaNotes(_ result: UpdateResult) -> Bool {
        guard result.app.recipeBundleID?.lowercased() == bundleID.lowercased() else { return false }
        let version = result.hasUpdate ? result.remote?.displayVersion : result.app.shortVersion
        return version?.wholeMatch(of: /[0-9]+(?:\.[0-9]+)+b[0-9]+/) != nil
    }

    // History: docs/app-audits/com-chabomakers-Antinote.md#历史与实测
    // Every description contains cumulative HTML. Split at release headings,
    // including the older h1 form, before the extractor deduplicates versions.
    // The beta feed XML-escapes the HTML and includes promoted stable releases.
    private static func notes(channel: ReleaseChannel, path: String) -> ChangelogRecipe {
        let escaped = channel == .beta
        let open = escaped ? "&lt;" : "<"
        let close = escaped ? "&gt;" : ">"
        let heading = #"\#(open)h[12]\#(close)Antinote Version "#
        let version = escaped ? #"[0-9]+(?:\.[0-9]+)+(?:b[0-9]+)?"# : #"[0-9]+(?:\.[0-9]+)+"#
        return ChangelogRecipe(
            bundleID: bundleID,
            source: URL(string: "https://antinote.io/updates/\(path)")!,
            entryPattern: heading + #"(?<version>\#(version))(?: \(beta\))?\#(open)/h[12]\#(close)\s*"#
                + #"\#(open)p\#(close)\#(open)strong\#(close)Release Date:\#(open)/strong\#(close)\s*(?<date>.*?)\#(open)/p\#(close)"#
                + #"(?<body>.*?)(?=\#(heading)|\#(open)/body\#(close))"#,
            itemPatterns: [
                #"\#(open)(?:p|li)\#(close)(?<item>.*?)\#(open)/(?:p|li)\#(close)"#,
            ],
            escapedMarkup: escaped,
            channel: channel,
            headingPattern: #"\#(open)h[1-4]\#(close)(?<heading>.*?)\#(open)/h[1-4]\#(close)"#)
    }
}
