import Foundation

enum com_adobe_Photoshop {
    static let set = AppRecipeSet(
        family: "com-adobe-Photoshop",
        changelogs: [
            // History: docs/app-audits/com-adobe-Photoshop.md#历史与实测
            // Adobe puts the latest notes below an h2. Older releases have a dated
            // accordion label and a separate content div identified by data-titleid.
            // Look ahead for the body so subsequent labels remain available to match.
            ChangelogRecipe(
                bundleID: "com.adobe.Photoshop",
                source: URL(string: "https://helpx.adobe.com/photoshop/desktop/whats-new/photoshop-on-desktop-release-notes.html")!,
                entryPattern:
                    #"(?:<h2>|<spectrum-accordion-item\b[^>]*\bdata-label=")"#
                    + #"(?<date>[A-Za-z]+\s+20\d{2})\s+\(version\s+(?<version>\d+(?:\.\d+)+)\)"#
                    + #"(?=(?:</h2>|"[^>]*\bdata-titleid="(?<key>[\w-]+)"[^>]*>.*?<div class="\k<key>">"#
                    + #"(?:\s*<div class="(?:aem-Grid|text\s)[^"]*">)*\s*<div class="cmp-text\s*">)"#
                    + #"(?<body>.*?)</div>)"#,
                itemPatterns: [#"<li\b[^>]*>(?<item>.*?)</li>"#],
                excludedChannels: [.beta],
                headingPattern: #"<h[34]\b[^>]*>(?<heading>.*?)</h[34]>"#),
        ])
}
