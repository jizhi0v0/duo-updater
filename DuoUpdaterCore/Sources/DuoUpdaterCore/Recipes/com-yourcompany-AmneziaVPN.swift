import Foundation

enum com_yourcompany_AmneziaVPN {
    static let bundleID = "com.yourcompany.AmneziaVPN"
    private static let releases = URL(string: "https://github.com/amnezia-vpn/amnezia-client/releases")!

    static let set = AppRecipeSet(
        family: "com-yourcompany-AmneziaVPN",
        changelogs: [
            // History: docs/app-audits/com-yourcompany-AmneziaVPN.md#历史与实测
            // Both tracks use four-part numeric tags. Read the selected tag's notes below
            // the installation instructions, retaining platform headings within the notes.
            ChangelogRecipe(
                bundleID: bundleID,
                source: releases,
                entryPattern: #"<a\b[^>]*\baria-current="page"[^>]*\bhref="/amnezia-vpn/amnezia-client/releases/tag/(?<version>[0-9]+(?:\.[0-9]+){3})"[^>]*>"#
                    + #".*?\bdata-test-selector="body-content"[^>]*>(?:(?!</div>).)*?"#
                    + #"<h2>(?:Changelog|What(?:'|’|&#39;)s Changed)</h2>(?<body>.*?)</div>"#,
                itemPatterns: [#"<(?:li\b[^>]*|p)>(?!<strong>Full Changelog</strong>)(?<item>.*?)</(?:li|p)>"#],
                maxEntries: 1,
                sourceTemplate: releases.absoluteString + "/tag/{version}",
                headingPattern: #"<h3>(?<heading>[^<]+)</h3>"#),
        ],
        changelogPages: [
            bundleID.lowercased(): releases,
            "e.amneziavpn": releases,
        ])

    static func matches(_ id: String?) -> Bool {
        id?.caseInsensitiveCompare(bundleID) == .orderedSame
    }

    /// A tag may arrive complete or split between marketing version and build.
    static func releaseTag(version: String?, build: String?) -> String? {
        guard let version else { return nil }
        if version.wholeMatch(of: /[0-9]+(?:\.[0-9]+){3}/) != nil { return version }
        guard version.wholeMatch(of: /[0-9]+\.[0-9]+\.[0-9]+/) != nil,
              let build, build.wholeMatch(of: /[0-9]+/) != nil else { return nil }
        return "\(version).\(build)"
    }
}
