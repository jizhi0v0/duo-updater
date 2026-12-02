import Foundation

enum com_adobe_lightroomCC {
    static let set = AppRecipeSet(
        family: "com-adobe-lightroomCC",
        changelogs: [
            // History: docs/app-audits/com-adobe-lightroomCC.md#历史与实测
            // The desktop and mobile lists share a page and reuse version numbers.
            // Only desktop headings precede the mobile section marker.
            ChangelogRecipe(
                bundleID: "com.adobe.lightroomCC",
                source: URL(string: "https://helpx.adobe.com/lightroom/desktop/troubleshooting/fixed-issues.html")!,
                entryPattern:
                    #"<h3\b[^>]*>\s*(?<date>[a-z]+\s+[0-9]{4})\s+(?:releases?\s+)?\(version\s+(?<version>[0-9]+(?:\.[0-9]+)+)\)(?:\s+releases?)?\s*</h3>"#
                    + #"(?=.*?<h2\b[^>]*>\s*<a\b[^>]*\bid="mobile")(?<body>.*?)(?=<h[23]\b)"#,
                itemPatterns: [#"<li\b[^>]*>(?<item>.*?)</li>"#]),
        ])
}
