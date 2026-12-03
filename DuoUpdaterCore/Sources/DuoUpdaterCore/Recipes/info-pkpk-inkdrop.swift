import Foundation

enum info_pkpk_inkdrop {
    static let bundleID = "info.pkpk.inkdrop"
    private static let base = URL(string: "https://dist.inkdrop.app/releases/")!
    private static let feed = base.appendingPathComponent("latest-mac.yml")
    private static let announcements = URL(string: "https://forum.inkdrop.app/c/announcements/14")!
    private static let rss = URL(string: "https://forum.inkdrop.app/c/announcements/14.rss")!
    private static let version = #"[0-9]+(?:\.[0-9]+)+"#
    // Only match the first ARM ZIP in "files", excluding the scalar Intel path.
    private static let armZip = #"(?m)^files:[ \t]*\r?\n(?:(?![ \t]*-[ \t]+url:[ \t]+inkdrop-[^\r\n]*-arm64-mac\.zip[ \t]*\r?$)[ \t]+[^\r\n]*\r?\n)*?[ \t]*-[ \t]+url:[ \t]+"#
    private static let digest = #"[A-Za-z0-9+/]{86}=="#
    private static let checksumLine = #"[ \t]*\r?\n[ \t]+sha512:[ \t]+"#

    // History: docs/app-audits/info-pkpk-inkdrop.md#历史与实测
    static let set = AppRecipeSet(
        family: "info-pkpk-inkdrop",
        probes: [
            // The bundle declares an S3 provider; this public CDN serves the
            // same manifest. Detect from its stable version even if the ARM
            // record is absent, but require the same version and digest for install.
            VendorProbeRecipe(
                bundleID: bundleID,
                url: feed,
                mode: .responseBody,
                versionPattern: #"(?m)^version:[ \t]+(\#(version))[ \t]*\r?$"#,
                downloadURL: URL(string: "https://www.inkdrop.app/download"),
                changelogURL: announcements,
                publishedAtPattern: #"(?m)^releaseDate:[ \t]+'([^'\r\n]+)'"#,
                install: VendorInstallSpec(
                    urlSource: .bodyTemplate(
                        "https://dist.inkdrop.app/releases/inkdrop-{0}-arm64-mac.zip",
                        fields: [
                            #"(?m)\Aversion:[ \t]+(\#(version))[ \t]*\r?\n\#(armZip)inkdrop-\1-arm64-mac\.zip\#(checksumLine)\#(digest)[ \t]*\r?$"#
                        ]),
                    kind: .zip,
                    checksumPattern: armZip + #"inkdrop-\#(version)-arm64-mac\.zip\#(checksumLine)(\#(digest))[ \t]*\r?$"#),
                installedVersionPattern: #"\A\#(version)\z"#),
        ],
        changelogs: [
            ChangelogRecipe(
                bundleID: bundleID,
                source: rss,
                entryPattern: #"<item>\s*<title>Inkdrop Desktop v(?<version>\#(version))</title>(?:(?!</item>).)*?<description><!\[CDATA\[(?<body>.*?)\]\]></description>(?:(?!</item>).)*?<pubDate>(?<date>[^<]+)</pubDate>"#,
                itemPatterns: [#"<li\b[^>]*>(?<item>.*?)</li>"#],
                headingPattern: #"<h[23]\b[^>]*>(?<heading>.*?)</h[23]>"#),
        ])
}
