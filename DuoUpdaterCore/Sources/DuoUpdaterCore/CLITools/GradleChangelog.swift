import Foundation

enum GradleChangelog {
    // The document title identifies the release. Patch pages list their fixes
    // before repeating the earlier patches and the base release's highlights.
    private static let recipe = ChangelogRecipe(
        bundleID: "gradle",
        source: URL(string: "https://docs.gradle.org/")!,
        entryPattern:
            #"<title>\s*Gradle (?<version>[0-9]+(?:\.[0-9]+)+) Release Notes\s*</title>.*?"#
            + #"<h1>\s*Gradle Release Notes\s*</h1>\s*(?:<h3 class="releaseinfo">[^<]*</h3>\s*)?"#
            + #"<p>(?:[^<]*?\(released\s*<a\b[^>]*>(?<date>[0-9]{4}-[0-9]{2}-[0-9]{2})</a>\))?.*?</p>\s*"#
            + #"(?<body>.*?)(?=<p>\s*Issues fixed in the |<hr\b|<section\b[^>]*class="table-of-contents"|<h2\b)"#,
        itemPatterns: [
            #"<li\b[^>]*>(?<item>.*?)</li>"#,
            #"<p>\s*(?!\s*(?:We would like to thank|Be sure to check out|We recommend))(?<item>.*?)</p>"#,
        ],
        maxEntries: 1,
        sourceTemplate: "https://docs.gradle.org/{version}/release-notes.html",
        headingPattern: #"<p>\s*(?<heading>[^<]+):</p>\s*<ul\b"#)

    static func source(for version: String) -> URL? {
        guard version.range(of: #"\A[0-9]+(?:\.[0-9]+)+\z"#, options: .regularExpression) != nil else {
            return nil
        }
        return recipe.resolvedSource(forVersion: version)
    }

    static func parse(_ html: String, version: String) -> Changelog? {
        guard let changelog = ChangelogExtractor.extract(from: html, using: recipe),
              changelog.entries.first?.version == version else { return nil }
        return changelog
    }
}
