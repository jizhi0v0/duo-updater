import Foundation

enum cn_apifox_app {
    static let bundleID = "cn.apifox.app"
    private static let changelog = URL(string: "https://docs.apifox.com/changelog")!

    // Both Mac feeds publish HTTP URLs. The same CDN paths serve the signed
    // archives over HTTPS, with the SHA-512 from the manifest still enforced.
    static func secureAssetURL(_ url: URL) -> URL {
        guard url.scheme == "http", url.host == "file-assets.apifox.com" else { return url }
        var components = URLComponents(url: url, resolvingAgainstBaseURL: true)
        components?.scheme = "https"
        return components?.url ?? url
    }

    // Version checks and assets come from each bundle's Electron manifest.
    // The docs place both tracks on one page, with a heading and an inline
    // date before the list items. Keep each entry within its own heading.
    // History: docs/app-audits/cn-apifox-app.md#历史与实测
    static let set = AppRecipeSet(
        family: "cn-apifox-app",
        changelogs: [
            notes(channel: .stable, suffix: ""),
            notes(channel: .alpha, suffix: #"-alpha\.[0-9]+"#),
        ])

    private static func notes(channel: ReleaseChannel, suffix: String) -> ChangelogRecipe {
        let version = #"[0-9]+(?:\.[0-9]+)+"# + suffix
        return ChangelogRecipe(
            bundleID: bundleID,
            source: changelog,
            entryPattern: #"<h2[^>]*>\s*(?<version>\#(version))(?=\s*<)(?:(?!</h2>).)*</h2>"#
                + #"(?:(?!<h2\b).)*?<code[^>]*>(?<date>\d{4}-\d{2}-\d{2})</code>"#
                + #"(?<body>.*?)(?=<h2\b|</article>|\z)"#,
            itemPatterns: [
                #"<div\b[^>]*data-type="list-item"[^>]*>(?:(?!<div\b[^>]*data-type="list-item").)*?<section\b[^>]*>(?<item>.*?)</section>"#,
            ],
            maxEntries: 40,
            channel: channel)
    }
}
