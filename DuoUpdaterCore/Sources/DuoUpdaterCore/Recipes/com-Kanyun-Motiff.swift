import Foundation

enum com_Kanyun_Motiff {
    private struct Edition {
        let bundleID: String
        let host: String
        let productID: String
        let prefix: String
        let downloads: URL

        var feed: URL {
            URL(string: "https://\(host)/tutor-app-version/win/app-versions/current?_productId=\(productID)&_hostProductId=\(productID)&version=0.0.0&platform=mac")!
        }
    }

    // History: docs/app-audits/com-Kanyun-Motiff.md#历史与实测
    // The download sites use distinct product IDs and signers. Keep the
    // version and the edition-specific DMG together even on the shared CDN.
    private static let editions = [
        Edition(bundleID: "com.Kanyun.Motiff", host: "www.yuanfudao.com", productID: "41000004",
                prefix: "miaoduo-", downloads: URL(string: "https://motiff.cn/download")!),
        Edition(bundleID: "com.Motiff.MotiffEng", host: "ke.cretaclass.com", productID: "41000008",
                prefix: "Motiff_", downloads: URL(string: "https://motiff.com/download")!),
    ]
    private static let current = #""currentVersion"\s*:\s*\{\s*"version"\s*:\s*""#
    private static let version = #"[0-9]+(?:\.[0-9]+){2}"#
    private static let cdn = "https://apphub.fbcontent.cn/ape-gallery/app/"

    static let set = AppRecipeSet(
        family: "com-Kanyun-Motiff",
        probes: editions.map { edition in
            let path = NSRegularExpression.escapedPattern(for: cdn + edition.prefix)
            return VendorProbeRecipe(
                bundleID: edition.bundleID, url: edition.feed, mode: .responseBody,
                versionPattern: #"\#(current)(\#(version))"\s*,\s*"url"\s*:\s*"\#(path)\1\.dmg""#,
                downloadURL: edition.downloads,
                install: VendorInstallSpec(
                    urlSource: .versionTemplate(cdn + edition.prefix + "{version}.dmg"), kind: .dmg))
        },
        changelogs: [
            ChangelogRecipe(
                bundleID: "com.Kanyun.Motiff",
                source: URL(string: "https://www.yuanfudao.com/tutor-app-version/win/app-versions/current?_productId=41000004&_hostProductId=41000004&version=0.0.0&platform=mac")!,
                entryPattern: #""alert"\s*:\s*\{(?<body>.*?)\}\s*,\s*"currentVersion"\s*:\s*\{\s*"version"\s*:\s*"(?<version>[0-9]+(?:\.[0-9]+){2})""#,
                itemPatterns: [#""alertText"\s*:\s*"(?<item>(?:[^"\\]|\\.)+)""#],
                mode: .json, stripTags: false, channel: .stable),
            ChangelogRecipe(
                bundleID: "com.Motiff.MotiffEng",
                source: URL(string: "https://ke.cretaclass.com/tutor-app-version/win/app-versions/current?_productId=41000008&_hostProductId=41000008&version=0.0.0&platform=mac")!,
                entryPattern: #""alert"\s*:\s*\{(?<body>.*?)\}\s*,\s*"currentVersion"\s*:\s*\{\s*"version"\s*:\s*"(?<version>[0-9]+(?:\.[0-9]+){2})""#,
                itemPatterns: [#""alertText"\s*:\s*"(?<item>(?:[^"\\]|\\.)+)""#],
                mode: .json, stripTags: false, channel: .stable),
        ])
}
