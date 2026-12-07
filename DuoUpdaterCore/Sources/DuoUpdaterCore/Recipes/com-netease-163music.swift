import Foundation

enum com_netease_163music {
    private static let bundleID = "com.netease.163music"
    private static let version = #"[0-9]+(?:\.[0-9]+)+"#
    private static let releaseData = #"\A\s*\{\s*"code"\s*:\s*200\s*,\s*"data"\s*:\s*\{\s*"#
    private static let appVersionKey = #""appVer"\s*:\s*""#
    private static let buildVersionKey = #""buildVer"\s*:\s*""#
    private static let separator = #""\s*,\s*"#
    private static let throughAppVersion = releaseData + appVersionKey + version + separator
    private static let notes = URL(string: "https://music.163.com/api/mac/appcast.xml")!

    // History: docs/app-audits/com-netease-163music.md#历史与实测
    static let set = AppRecipeSet(
        family: "com-netease-163music",
        probes: [
            // The public website JSON gives the product version, CFBundleVersion
            // and native ARM disk image in one release object. Compare the build
            // because the vendor can publish successive builds of one product
            // version. Developer ID installation is gated on Team 43B53CMF9D.
            VendorProbeRecipe(
                bundleID: bundleID,
                url: URL(string: "https://music.163.com/api/mac/package/download/latest?arch=arm64&productName=music")!,
                mode: .responseBody,
                versionPattern: throughAppVersion + buildVersionKey + #"([0-9]+)"(?=\s*[,}])"#,
                downloadURL: URL(string: "https://music.163.com/download")!,
                versionIsBuild: true,
                displayVersionPattern: releaseData + appVersionKey + "(\(version))" + separator,
                install: VendorInstallSpec(
                    urlSource: .bodyPattern(
                        throughAppVersion + buildVersionKey + #"[0-9]+"# + separator
                        + #""downloadUrl"\s*:\s*"(https://d1\.music\.126\.net/dmusic/NeteaseCloudMusic_Music_official_\#(version)\.[0-9]+_arm64\.dmg)""#),
                    kind: .dmg),
                hostRequirement: .init(architectures: [.arm64])),
        ],
        changelogs: [
            // The public Sparkle feed provides historical notes. Title and
            // description swap positions between releases, so bind all captures
            // within one item. Its coverage trails the website download API.
            ChangelogRecipe(
                bundleID: bundleID,
                source: notes,
                entryPattern: #"<item\b[^>]*>(?=(?:(?!</item>).)*?<title>\s*(?<version>\#(version))\s*</title>)"#
                    + #"(?=(?:(?!</item>).)*?<pubDate>(?<date>[^<]+)</pubDate>)"#
                    + #"(?:(?!</item>).)*?<description>\s*<!\[CDATA\[(?<body>.*?)\]\]>\s*</description>(?:(?!</item>).)*?</item>"#,
                itemPatterns: [#"<li\b[^>]*>(?<item>.*?)</li>"#],
                channel: .stable,
                acknowledgedStaleEntry: "3.1.8"),
        ])
}
