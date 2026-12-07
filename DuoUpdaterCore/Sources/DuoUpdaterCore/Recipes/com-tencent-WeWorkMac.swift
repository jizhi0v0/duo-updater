import Foundation

enum com_tencent_WeWorkMac {
    private static let bundleID = "com.tencent.WeWorkMac"
    private static let website = URL(string: "https://work.weixin.qq.com/")!
    private static let prefix = #"https://dldir1\.qq\.com/foxmail/wecom-mac/updatebzl/WeCom_"#
    private static let marketing = #"[0-9]+(?:\.[0-9]+){2}"#
    private static let suffix = #"\.[0-9]+_Apple\.dmg"#

    static let set = AppRecipeSet(
        family: "com-tencent-WeWorkMac",
        probes: [
            // History: docs/app-audits/com-tencent-WeWorkMac.md#历史与实测
            // The Apple Silicon download is a redirect to a signed DMG.
            // Marketing version drives ordering: the build suffix can decrease.
            VendorProbeRecipe(
                bundleID: bundleID,
                url: URL(string: "https://work.weixin.qq.com/wework_admin/commdownload?platform=mac_arm64")!,
                mode: .redirectFilename,
                versionPattern: #"\A\#(prefix)(\#(marketing))\#(suffix)\z"#,
                downloadURL: website,
                changelogURL: website,
                install: VendorInstallSpec(
                    urlSource: .bodyPattern(#"\A(\#(prefix + marketing + suffix))\z"#),
                    kind: .dmg),
                followRedirects: false,
                hostRequirement: .init(architectures: [.arm64])),
        ],
        changelogs: [
            ChangelogRecipe(
                bundleID: bundleID.lowercased(),
                source: website,
                entryPattern: #"<a class="index_log_section_title[^"]*"[^>]*>\s*企业微信\s+(?<version>[0-9]+(?:\.[0-9]+){2}).*?<time[^>]*>(?<date>[0-9-]+)</time></a>\s*<ol\b[^>]*>(?<body>.*?)</ol>"#,
                itemPatterns: [#"<span class="index_log_section_list_item_des">\s*(?:<span[^>]*>)?\s*(?:-\s*)?(?<item>.*?)</span>"#],
                headingPattern: #"<span class="index_log_section_list_item_title">[0-9]+\.&nbsp;\s*(?:<span[^>]*>)?(?<heading>.*?)</span>"#,
                acceptLanguage: "zh-CN"),
        ])
}
