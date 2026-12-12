import Foundation

enum com_netease_mumu_nemux {
    static let bundleID = "com.netease.mumu.nemux"
    private static let feed = URL(string: "https://mumu.nie.netease.com/api/mac/pro/appcast/alter?architecture=arm64&version=0.0.0")!
    private static let version = #"[0-9]+(?:\.[0-9]+){2}"#
    private static let player = #"\{(?=[^{}]*"name"\s*:\s*"player")"#
    private static let base = "https://a11.gdl.netease.com/MuMuPlayer_"

    // History: docs/app-audits/com-netease-mumu-nemux.md#历史与实测
    // Select the Chinese player archive, excluding other components and
    // the international launcher. The 32-hex checksum is shorter than SHA-256.
    static let set = AppRecipeSet(
        family: "com-netease-mumu-nemux",
        probes: [
            VendorProbeRecipe(
                bundleID: bundleID, url: feed, mode: .responseBody,
                versionPattern: #"\#(player)(?=[^{}]*"version"\s*:\s*"(\#(version))")[^{}]*"downloadLink"\s*:\s*"\#(NSRegularExpression.escapedPattern(for: base))\1_default\.tar\.gz""#,
                downloadURL: URL(string: "https://mumu.163.com/mac/"),
                install: VendorInstallSpec(
                    urlSource: .versionTemplate(base + "{version}_default.tar.gz"), kind: .tarGz)),
        ],
        changelogs: [
            ChangelogRecipe(
                bundleID: bundleID, source: feed,
                entryPattern: #"\#(player)(?=[^{}]*"version"\s*:\s*"(?<version>\#(version))")[^{}]*"releaseNote"\s*:\s*"(?<body>(?:[^"\\]|\\.)*)""#,
                itemPatterns: [#"(?:^|\\[nr])[ \t]*(?:-[ \t]+)?(?<item>(?:[^\\]|\\(?![nr]).)+)"#],
                mode: .json, stripTags: false, channel: .stable),
        ])
}
