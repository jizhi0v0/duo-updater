import Foundation

enum com_tencent_meeting {
    private static let bundleID = "com.tencent.meeting"
    private static let notes = URL(string: "https://meeting.tencent.com/support/version/index.html?app_instance_id=1&app_lang=zh-cn")!
    private static let request = URL(string: "https://meeting.tencent.com/web-service/query-download-info"
        + "?q=%5B%7B%22package-type%22%3A%22app%22%2C%22channel%22%3A%220300000000%22%2C"
        + "%22platform%22%3A%22mac%22%2C%22arch%22%3A%22arm64%22%7D%5D&nonce=1234567890123456")!
    private static let prefix =
        #"https://updatecdn\.meeting\.qq\.com/cos/[a-f0-9]{32}/TencentMeeting_0300000000_"#
    private static let marketing = #"[0-9]+(?:\.[0-9]+){2}"#
    private static let suffix = #"\.[0-9]+\.publish\.arm64\.officialwebsite\.dmg"#

    static let set = AppRecipeSet(
        family: "com-tencent-meeting",
        probes: [
            // History: docs/app-audits/com-tencent-meeting.md#历史与实测
            // The official Mac channel uses three marketing segments in the
            // bundle. Its final package segment is a non-monotonic build number.
            VendorProbeRecipe(
                bundleID: bundleID,
                url: request,
                mode: .responseBody,
                versionPattern: #""url"\s*:\s*"\#(prefix)(\#(marketing))\#(suffix)""#,
                downloadURL: URL(string: "https://meeting.tencent.com/download/"),
                changelogURL: notes,
                publishedAtPattern: #""sub-date"\s*:\s*"([0-9]{4}-[0-9]{2}-[0-9]{2})""#,
                install: VendorInstallSpec(
                    urlSource: .bodyPattern(#""url"\s*:\s*"(\#(prefix + marketing + suffix))""#),
                    kind: .dmg),
                hostRequirement: .init(architectures: [.arm64])),
        ],
        changelogs: [
            // The first active platform under the Tencent Meeting app is macOS.
            // The contiguous matches stop at the next platform panel.
            ChangelogRecipe(
                bundleID: bundleID,
                source: notes,
                entryPattern: #"(?:\A.*?<a id="Mac">macOS</a>.*?<div class="mt-tabs-panel is-active"><div class="mt-tabs-panel-inner"><div class="mt-version-detail-list">|\G)<div class="mt-version-detail"><div class="mt-version-detail__title">V(?<version>[0-9]+(?:\.[0-9]+){2}) 版本更新<span[^>]*>发布于：<!-- -->(?<date>[0-9-]+)</span></div>(?<body>.*?)(?=<div class="mt-version-detail">|<div class="mt-tabs-panel\b)"#,
                itemPatterns: [#"<p[^>]*>(?!\s*(?:<span[^>]*>\s*)?<strong>)(?<item>.*?)</p>"#,
                               #"<strong>(?<item>.*?)</strong>"#],
                headingPattern: #"<strong>(?<heading>.*?)</strong>"#,
                acknowledgedStaleEntry: "3.48.0"),
        ])
}
