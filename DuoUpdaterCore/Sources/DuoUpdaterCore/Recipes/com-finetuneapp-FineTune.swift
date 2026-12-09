import Foundation

enum com_finetuneapp_FineTune {
    static let bundleID = "com.finetuneapp.FineTune"
    static let appcast = URL(string: "https://raw.githubusercontent.com/ronitsingh10/FineTune/main/appcast.xml")!
    private static let releases = URL(string: "https://github.com/ronitsingh10/FineTune/releases")!
    private static let sectionTitle = #"\p{So}[\p{So}\uFE0F\u200D]*\s+(?:<strong>[^<]+</strong>|[^<]+)"#

    static let set = AppRecipeSet(
        family: "com-finetuneapp-FineTune",
        changelogs: [
            // History: docs/app-audits/com-finetuneapp-FineTune.md#历史与实测
            // The appcast supplies signed updates. The public Releases page contains
            // the notes, with emoji-led paragraphs as section and feature headings.
            ChangelogRecipe(
                bundleID: bundleID,
                source: releases,
                entryPattern: #"<section\b[^>]*\bid="release-v(?<version>[0-9]+(?:\.[0-9]+)+)"[^>]*>"#
                    + #"(?:(?!</section>|>Pre-release<).)*?<relative-time\b[^>]*datetime="(?<date>[0-9]{4}-[0-9]{2}-[0-9]{2})T[^"]*"[^>]*>"#
                    + #"(?:(?!</section>|>Pre-release<).)*?<div\b[^>]*class="markdown-body[^"]*"[^>]*>(?<body>(?:(?!</section>).)*?)"#
                    + #"(?=<h2>\s*(?:What's Changed|New Contributors)\s*</h2>|</div>\s*</div>)"#,
                itemPatterns: [
                    #"<li\b[^>]*>(?<item>.*?)</li>"#,
                    #"<p>(?!\#(sectionTitle)</p>|<strong>Full Changelog</strong>)(?<item>.*?)</p>"#,
                ],
                headingPattern: #"<p>(?<heading>\#(sectionTitle))</p>"#),
        ],
        sparkleFeeds: [
            // The initial distribution predates Sparkle. Bundles with their own
            // declaration continue to use that declaration and its bundled key.
            bundleID.lowercased(): appcast,
        ],
        changelogPages: [bundleID: releases])
}
