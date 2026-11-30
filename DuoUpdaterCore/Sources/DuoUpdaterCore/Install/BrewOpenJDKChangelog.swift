import Foundation

extension BrewCLIChangelog {
    /// The OpenJDK Backports Monitor exports public JBS data for an exact Fix Version.
    /// The report's generation time is not the release date.
    func openJDKDocument(version: String, exact: String) -> BrewChangelogDocument? {
        let archive = "https://builds.shipilev.net/backports-monitor/"
        let path = archive + "release-notes-\(version)"
        let source = URL(string: path + ".txt")!
        let page = URL(string: path + ".html")!

        let jep = #" {2}JEP[ \t]+[0-9]+:[ \t]+"#
        let authoredNote = #" {4}JDK-[0-9]+:[ \t]+"#
        let fixedIssue = #" {2}\(P[0-9]+\)[ \t]+JDK-[0-9]+:[ \t]+"#
        let row = "(?:" + jep + "|" + authoredNote + "|" + fixedIssue + ")"
        let gap = #"\r?\n(?:[ \t]*\r?\n)*"#
        let component = #"[A-Za-z][A-Za-z0-9_./():-]*"#
        let headings = #"JAVA ENHANCEMENT PROPOSALS \(JEP\)|RELEASE NOTES|ALL FIXED ISSUES, BY COMPONENT AND PRIORITY|"#
            + component
        let recipe = ChangelogRecipe(
            bundleID: rawValue, source: source,
            entryPattern: #"(?m)\ARELEASE NOTES FOR:[ \t]+"# + exact
                + #"[ \t]*\r?\n=+[ \t]*\r?\n(?<body>.*?)(?=^CARRIED OVER FROM PREVIOUS RELEASES:|^RELEASE NOTES FOR:|\z)"#,
            itemPatterns: [
                #"(?m)^(?<item>"# + row + #"\S[^\r\n]*(?:"# + gap + #" {6,}\S[^\r\n]*)*)"#
            ],
            stripTags: false, markdownSource: true, maxEntries: 1, versionFromTemplate: true,
            headingPattern: #"(?m)^(?<heading>"# + headings + #"):[ \t]*(?="# + gap
                + "(?:" + component + #":[ \t]*"# + gap + ")?" + row + ")")
        return BrewChangelogDocument(source: source, page: page, notFoundPage: URL(string: archive)) { text in
            ChangelogExtractor.extract(from: text, using: recipe, version: version)
        }
    }
}
