import Foundation

enum com_bilibili_bcutcreator {
    static let bundleID = "com.bilibili.bcutcreator"
    private static let feed = URL(string: "https://member.bilibili.com/x/bcut/pc/upgrade/web?version=0&client_type=1")!
    private static let current = #""data"\s*:\s*\{\s*"version"\s*:\s*""#
    private static let version = #"[0-9]+(?:\.[0-9]+){2}"#
    private static let arm = #""arm_pkg_url"\s*:\s*""#
    private static let base = #"https://boss\.hdslb\.com/bcut_pc_pkg/static/[a-f0-9]{32}/BCUT-"#
    private static let suffix = #"-[0-9]+-arm\.dmg"#

    // History: docs/app-audits/com-bilibili-bcutcreator.md#历史与实测
    // The first package targets Intel. Both plist versions omit the
    // numeric package build between the marketing version and the CPU.
    static let set = AppRecipeSet(
        family: "com-bilibili-bcutcreator",
        probes: [
            VendorProbeRecipe(
                bundleID: bundleID, url: feed, mode: .responseBody,
                versionPattern: #"\#(current)(\#(version))"[^}]*?\#(arm)\#(base)\1\#(suffix)""#,
                downloadURL: URL(string: "https://bcut.bilibili.cn/"),
                install: VendorInstallSpec(
                    urlSource: .bodyPattern(#"\#(arm)(\#(base)\#(version)\#(suffix))""#), kind: .dmg)),
        ],
        changelogs: [
            ChangelogRecipe(
                bundleID: bundleID, source: feed,
                entryPattern: #"\#(current)(?<version>\#(version))"\s*,\s*"info"\s*:\s*"(?<body>(?:[^"\\]|\\.)*)""#,
                itemPatterns: [#"(?i)(?:\\u003c|<)(?:p|br\s*/?)(?:\\u003e|>)(?<item>.*?)(?=\\u003c|<|$)"#],
                mode: .json, channel: .stable),
        ])
}
