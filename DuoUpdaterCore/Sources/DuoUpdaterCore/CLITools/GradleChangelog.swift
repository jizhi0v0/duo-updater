import Foundation

enum GradleChangelog {
    static let releases = URL(string: "https://gradle.org/releases/")!

    // The document title identifies the release. Patch pages list their fixes
    // before repeating the earlier patches and the base release's highlights.
    private static let recipe = ChangelogRecipe(
        bundleID: "gradle",
        source: URL(string: "https://docs.gradle.org/")!,
        entryPattern:
            #"<title>\s*Gradle (?<version>[0-9]+(?:\.[0-9]+)+) Release Notes\s*</title>.*?"#
            + #"<h1>\s*Gradle Release Notes\s*</h1>\s*(?:<h3 class="releaseinfo">[^<]*</h3>\s*)?"#
            + #"<p>(?:[^<]*?\((?:released\s+)?<a\b[^>]*>(?<date>[0-9]{4}-[0-9]{2}-[0-9]{2})</a>\))?.*?</p>\s*"#
            + #"(?<body>.*?)(?=<p>\s*(?:Issues fixed in (?:the )?(?!this\b|current\b)[\w-]+ patch release"#
            + #"|We would like to thank|Be sure to check out)"#
            + #"|<hr\b|<section\b[^>]*class="table-of-contents"|<h2\b)"#,
        itemPatterns: [
            // Feature releases can mix prose highlights and security lists.
            // Skip the list labels here because headingPattern renders them.
            #"(?!<p>\s*(?:We recommend (?:users )?upgrad"#
            + #"|This is the [^<]*patch release for Gradle|This patch release includes bug fixes and improvements\."#
            + #"|[^<]+:\s*</p>\s*<ul\b))"#
            + #"<(?<tag>li|p)\b[^>]*>(?<item>.*?)</\k<tag>>"#,
        ],
        maxEntries: 1,
        sourceTemplate: "https://docs.gradle.org/{version}/release-notes.html",
        headingPattern: #"<p>\s*(?<heading>[^<]+):\s*</p>\s*<ul\b"#)

    static func source(for version: String) -> URL? {
        guard version.range(of: #"\A[0-9]+(?:\.[0-9]+)+\z"#, options: .regularExpression) != nil else {
            return nil
        }
        return recipe.resolvedSource(forVersion: version)
    }

    static func parse(_ html: String, version: String) -> Changelog? {
        guard let changelog = ChangelogExtractor.extract(from: html, using: recipe),
              let entry = changelog.entries.first, entry.version == version else { return nil }
        // Some older patch pages copy the feature release's intro verbatim.
        // A patch without a date or a fix section falls back to the official page.
        if entry.date == nil, entry.content.isEmpty,
           let patch = version.split(separator: ".").dropFirst(2).first, patch != "0" {
            return nil
        }
        return changelog
    }
}
