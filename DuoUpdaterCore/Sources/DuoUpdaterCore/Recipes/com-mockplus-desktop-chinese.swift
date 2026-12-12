import Foundation

enum com_mockplus_desktop_chinese {
    static let bundleID = "com.mockplus.desktop.chinese"
    private static let feed = URL(string: "https://api.mockplus.com/v6/software/checkNewerVersionForMockupV2?name=MockplusClassic&version=latest&platform=mac")!
    private static let version = #"[0-9]+(?:\.[0-9]+){1,3}"#

    // History: docs/app-audits/com-mockplus-desktop-chinese.md#历史与实测
    // Only Classic uses this endpoint. Its distribution-signed ZIP is
    // rejected by Gatekeeper, so leave the download on the vendor's site.
    static let set = AppRecipeSet(
        family: "com-mockplus-desktop-chinese",
        probes: [
            VendorProbeRecipe(
                bundleID: bundleID, url: feed, mode: .responseBody,
                versionPattern: #""value"\s*:\s*\{\s*"version"\s*:\s*"(\#(version))""#,
                downloadURL: URL(string: "https://www.mockplus.com/download/mockplus-classic")),
        ],
        changelogs: [
            ChangelogRecipe(
                bundleID: bundleID, source: feed,
                entryPattern: #""version"\s*:\s*"(?<version>\#(version))"\s*,\s*"addTime"\s*:\s*"(?<date>[0-9-]+)T[^"]+"\s*,\s*"updateLog"\s*:\s*"(?<body>(?:[^"\\]|\\.)*)""#,
                itemPatterns: [#"(?:^|\\[nr])[ \t]*(?:(?:[0-9]+\.|-)[ \t]*)?(?<item>(?:[^\\]|\\(?![nr]).)+)"#],
                mode: .json, stripTags: false,
                channel: .stable),
        ])
}
