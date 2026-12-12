import Foundation

enum com_tencent_Lemon {
    private static let bundleID = "com.tencent.Lemon"
    private static let feed = URL(string: "https://lemon.guanjia.qq.com/latest/package?version=newTag")!
    private static let latest = #""latest"\s*:\s*\{[^{}]*?"downloadurl"\s*:\s*""#
    private static let prefix = #"https://pm\.myapp\.com/invc/xfspeed/qqpcmgr/module_update/[0-9a-fA-F]+/Lemon"#
    private static let version = #"[0-9]+(?:\.[0-9]+){2}"#

    static let set = AppRecipeSet(
        family: "com-tencent-Lemon",
        probes: [
            // History: docs/app-audits/com-tencent-Lemon.md#历史与实测
            // The same response also contains older distributor packages.
            // Use the version in the main download filename for both decisions.
            VendorProbeRecipe(
                bundleID: bundleID, url: feed, mode: .responseBody,
                versionPattern: #"\#(latest + prefix)(\#(version))\.dmg""#,
                downloadURL: URL(string: "https://lemon.qq.com/")!,
                install: VendorInstallSpec(
                    urlSource: .bodyPattern(#"\#(latest)(\#(prefix + version)\.dmg)""#),
                    kind: .dmg)),
        ],
        changelogs: [
            ChangelogRecipe(
                bundleID: bundleID, source: feed,
                entryPattern: #""version"\s*:\s*"(?<version>\#(version))"[^{}]*?"updateDate"\s*:\s*"(?<date>[0-9/]+)""#
                    + #"[^{}]*?"versionInfo"\s*:\s*"(?<body>(?:[^"\\]|\\.)+)""#,
                itemPatterns: [#"(?:^|---br---)\s*(?:\d+[、.]\s*)?(?<item>.+?)(?=---br---|$)"#],
                mode: .json),
        ])
}
