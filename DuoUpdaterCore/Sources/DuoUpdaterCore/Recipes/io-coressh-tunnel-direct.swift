import Foundation

enum io_coressh_tunnel_direct {
    static let set = AppRecipeSet(
        family: "io-coressh-tunnel-direct",
        changelogs: [
            // History: docs/app-audits/io-coressh-tunnel-direct.md#历史与实测
            // The localized page uses a major version in h1 and the release in h2.
            ChangelogRecipe(
                bundleID: "io.coressh.tunnel-direct",
                source: URL(string: "https://codinn.com/update/tunnel/appcast.xml")!,
                entryPattern: #"<h2\b[^>]*>(?:Version|版本)\s+(?<version>[0-9.]+)\s+[-–—]\s+(?<date>[0-9-]+)</h2>(?<body>.*?)(?=<h2\b|</body>)"#,
                itemPatterns: [#"<(?:li|p)>(?<item>.*?)(?:</li>|</p>)"#],
                feedPagePattern: #"^https://codinn\.com/update/tunnel/Core%20Tunnel-[0-9.]+%20\([0-9]+\)\.(?:en|zh)\.html$"#),
        ])
}
