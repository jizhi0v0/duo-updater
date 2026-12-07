import Foundation

enum com_lemon_lvpro {
    static let bundleID = "com.lemon.lvpro"
    private static let endpoint = URL(string: "https://lv-api-hl.ulikecam.com/service/settings/v3/"
        + "?&aid=3704&rom_version=9965&version_code=328960&channel=jianyingpro_0&device_platform=mac")!
    private static let prefix = #"https://lf[0-9]+-package\.vlabstatic\.com/obj/faceu-packages/Jianying_"#
    private static let suffix = #"_[0-9]+_jianyingpro_0_creatortool_nosandbox\.dmg"#
    private static let stableURL = #""lastest_stable_url"\s*:\s*""#

    static let set = AppRecipeSet(
        family: "com-lemon-lvpro",
        probes: [
            // History: docs/app-audits/com-lemon-lvpro.md#历史与实测
            // The stable DMG and notes have dedicated fields. The generic update
            // and sync keys can advertise beta builds in this same response.
            VendorProbeRecipe(
                bundleID: bundleID,
                url: endpoint,
                mode: .responseBody,
                versionPattern: #"\#(stableURL + prefix)([0-9]+)_([0-9]+)_([0-9]+)\#(suffix)""#,
                downloadURL: URL(string: "https://www.jianying.com/web/professional"),
                install: VendorInstallSpec(
                    urlSource: .bodyPattern(#"\#(stableURL)(\#(prefix)[0-9]+_[0-9]+_[0-9]+\#(suffix))""#),
                    kind: .dmg)),
        ],
        changelogs: [
            ChangelogRecipe(
                bundleID: bundleID,
                source: endpoint,
                entryPattern: #""lastest_stable_update_content"\s*:\s*"(?:\\n)*剪映专业版\s+(?<version>[0-9]+(?:\.[0-9]+){2})最新版来啦！\\n(?<body>(?:[^"\\]|\\.)+)""#,
                itemPatterns: [#"(?:^|\\n)\s*-\s*(?<item>.*?)(?=\\n|$)"#],
                mode: .json,
                maxEntries: 1,
                excludedChannels: [.beta]),
        ])
}
