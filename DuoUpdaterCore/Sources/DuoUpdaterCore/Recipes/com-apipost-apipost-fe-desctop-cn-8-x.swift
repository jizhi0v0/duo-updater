import Foundation

enum com_apipost_apipost_fe_desctop_cn_8_x {
    static let bundleID = "com.apipost.apipost.fe.desctop.cn.8.x"
    private static let downloads = URL(string: "https://www.apipost.cn/download.html")!
    private static let notes = URL(string: "https://wiki.apipost.cn/docs/changelog")!
    private static let version = #"8\.[0-9]+\.[0-9]+"#
    private static let mac = #"https://www\.apipost\.cn/dl\.php\?client=Mac&arch=arm64&version="#

    // History: docs/app-audits/com-apipost-apipost-fe-desctop-cn-8-x.md#历史与实测
    // The major version is part of the identity. Keep the public link
    // rather than the short-lived CDN URL returned by its redirect.
    static let set = AppRecipeSet(
        family: "com-apipost-apipost-fe-desctop-cn-8-x",
        probes: [
            VendorProbeRecipe(
                bundleID: bundleID, url: downloads, mode: .responseBody,
                versionPattern: #"href="\#(mac)(\#(version))""#,
                downloadURL: downloads, changelogURL: notes,
                install: VendorInstallSpec(
                    urlSource: .bodyPattern(#"href="(\#(mac)\#(version))""#), kind: .dmg)),
        ],
        changelogs: [
            ChangelogRecipe(
                bundleID: bundleID, source: notes,
                entryPattern: #"<h2\b[^>]*>【(?<version>\#(version))】[^<]*(?:<a\b[^>]*>[^<]*</a>)?</h2>\s*<blockquote><p>(?<date>[0-9-]+)\s*</p></blockquote>(?<body>.*?)(?=<h2\b|</article>)"#,
                itemPatterns: [
                    #"<li>(?<item>.*?)</li>"#,
                    #"(?:<p>|<br>)(?<item>.*?)(?=<br>|</p>)"#,
                ],
                channel: .stable,
                headingPattern: #"<p>[^<]*<strong>\s*(?<heading>[^<]+)</strong></p>"#),
        ])
}
