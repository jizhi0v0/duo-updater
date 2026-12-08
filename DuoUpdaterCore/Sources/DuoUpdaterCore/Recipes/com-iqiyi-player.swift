import Foundation

enum com_iqiyi_player {
    private static let bundleID = "com.iqiyi.player"
    private static let endpoint = URL(string:
        "https://mesh.if.iqiyi.com/update/download/page?cid=web-0-0&platform=pc&sys=macos")!
    private static let page = URL(string: "https://www.iqiyi.com/appstore.html")!
    private static let version = #"[0-9]+(?:\.[0-9]+)+"#
    private static let macDownload = #"\{\s*"system"\s*:\s*"macos"\s*,\s*"selected"\s*:\s*true\s*,"#
    private static let property = #"(?:[^{}"]|"(?:[^"\\]|\\.)*")*"#
    private static let dmg = #"https://static-d\.iqiyi\.com/ext/common/iQIYIMedia_[0-9]+\.dmg"#
    private static let asset = macDownload + property + #",\s*"url"\s*:\s*""#
    private static let day = #"[0-9]{4}-[0-9]{1,2}-[0-9]{1,2}"#

    static let set = AppRecipeSet(
        family: "com-iqiyi-player",
        probes: [
            // History: docs/app-audits/com-iqiyi-player.md#历史与实测
            // The site's Mac download object pairs the version and DMG. The
            // page shell and the App Store can advertise a newer version.
            VendorProbeRecipe(
                bundleID: bundleID, url: endpoint, mode: .responseBody,
                versionPattern: #"\#(asset + dmg)"\s*,\s*"version"\s*:\s*"(\#(version))""#,
                downloadURL: page,
                changelogURL: page,
                publishedAtPattern: #"\#(asset + dmg)"\#(property),\s*"time"\s*:\s*"(\#(day))更新""#,
                install: VendorInstallSpec(
                    urlSource: .bodyPattern(#"\#(asset)(\#(dmg))""#),
                    kind: .dmg)),
        ],
        changelogs: [
            ChangelogRecipe(
                bundleID: bundleID, source: endpoint,
                entryPattern: #""mainDownload"\s*:\s*\{\s*"system"\s*:\s*"macos""#
                    + #"\#(property)\{\#(property)\}\#(property),"version"\s*:\s*"(?<version>\#(version))""#
                    + #"\#(property),\s*"time"\s*:\s*"(?<date>\#(day))更新""#
                    + #"\s*,\s*"updateInfo"\s*:\s*\{\s*"text"\s*:\s*"(?<body>(?:[^"\\]|\\.)+)""#,
                itemPatterns: [#"(?:^|(?<=\${4}))\s*(?:[0-9]+\.\s*)?(?<item>(?:[^$]|\$(?!\$\$\$))+)"#],
                mode: .json, maxEntries: 1),
        ])
}
