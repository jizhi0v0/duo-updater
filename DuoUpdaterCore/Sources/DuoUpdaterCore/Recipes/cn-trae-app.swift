import Foundation

enum cn_trae_app {
    private static let bundleID = "cn.trae.app"
    private static let changelog = URL(string: "https://docs.trae.cn/ide_changelog")!
    private static let entry = com_trae_app.darwinEntry(arch: .arm64, region: "cn")

    // The CN download page uses its own API. Its public desktop manifest is
    // separate from TraeWork, enterprise and international releases.
    // History: docs/app-audits/cn-trae-app.md#历史与实测
    static let set = AppRecipeSet(
        family: "cn-trae-app",
        probes: [
            VendorProbeRecipe(
                bundleID: bundleID,
                url: URL(string: "https://api.trae.cn/icube/api/v1/native/version/trae/cn/latest")!,
                mode: .responseBody,
                versionPattern: entry + #"[^{}]*?"version"\s*:\s*"([0-9]+(?:\.[0-9]+)+)""#,
                downloadURL: URL(string: "https://www.trae.cn/ide/download"),
                changelogURL: changelog,
                install: VendorInstallSpec(
                    urlSource: .bodyPattern(entry
                        + #"[^{}]*?"url"\s*:\s*"(https://lf-cdn\.trae\.com\.cn/obj/trae-com-cn/pkg/app/releases/stable/[0-9.]+/darwin/(?i:trae(?:_|%20)cn)-darwin-arm64\.dmg)""#),
                    kind: .dmg),
                hostRequirement: VendorHostRequirement(architectures: [.arm64])),
        ],
        changelogs: [
            ChangelogRecipe(
                bundleID: bundleID,
                source: changelog,
                entryPattern: #"<h2\b[^>]*>(?<date>\d{4}\s*年\s*\d{1,2}\s*月\s*\d{1,2}\s*日[^<]*)</h2>\s*<p>\s*TRAE\s+v?(?:[0-9]+(?:\.[0-9]+){2}\s*[～~–-]\s*v?)*(?<version>[0-9]+(?:\.[0-9]+){2})\s+版本[^<]*</p>(?<body>.*?)(?=<h2\b|</div>|\z)"#,
                itemPatterns: [
                    #"<li[^>]*>(?!\s*<strong>[^<]+</strong>\s*<ul\b)(?<item>.*?)</li>"#,
                ],
                maxEntries: 40,
                headingPattern: #"<li[^>]*>\s*<strong>(?<heading>[^<]+)</strong>\s*<ul\b"#),
        ])
}
