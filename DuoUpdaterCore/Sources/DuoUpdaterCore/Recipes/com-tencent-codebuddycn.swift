import Foundation

enum com_tencent_codebuddycn {
    static let bundleID = "com.tencent.codebuddycn"
    private static let changelog = URL(string: "https://www.codebuddy.cn/docs/ide/release-notes/release-notes")!
    private static let build = #"[0-9]+(?:\.[0-9]+){2}"#

    // The download button's IDE endpoint publishes the bundle's
    // genieUpdateVersion and matching ZIP. Use SHA-256 when published.
    // History: docs/app-audits/com-tencent-codebuddycn.md#历史与实测
    static let set = AppRecipeSet(
        family: "com-tencent-codebuddycn",
        probes: [
            VendorProbeRecipe(
                bundleID: bundleID,
                url: URL(string: "https://www.codebuddy.cn/v2/update?platform=ide-darwin-arm64")!,
                mode: .responseBody,
                versionPattern: #""productVersion"\s*:\s*"(\#(build)\.[0-9]+)""#,
                downloadURL: URL(string: "https://www.codebuddy.cn/downloads/"),
                changelogURL: changelog,
                versionIsBuild: true,
                buildNamespace: .vendor,
                displayVersionPattern: #""productVersion"\s*:\s*"(\#(build))\.[0-9]+""#,
                publishedAtPattern: #""timestamp"\s*:\s*([0-9]{9,})"#,
                install: VendorInstallSpec(
                    urlSource: .bodyPattern(
                        #""url"\s*:\s*"(https://download\.codebuddy\.cn/aiide/darwin-arm64/(?:CodeBuddy|WorkBuddyCode)-darwin-arm64-\#(build)\.[0-9]+-[0-9a-f]+-cn\.zip)""#),
                    kind: .zip,
                    checksumPattern: #""sha256hash"\s*:\s*"([0-9a-fA-F]{64})""#,
                    checksumFormat: .sha256Hex),
                hostRequirement: VendorHostRequirement(architectures: [.arm64])),
        ],
        changelogs: [
            ChangelogRecipe(
                bundleID: bundleID,
                source: changelog,
                entryPattern: #"<h3[^>]*>\s*(?<version>[0-9]+(?:\.[0-9]+)+)(?:\s*\((?<date>[0-9-]+)\))?(?:(?!</h3>).)*</h3>(?<body>.*?)(?=<h[1-3]\b|</main>|\z)"#,
                itemPatterns: [#"<li[^>]*>(?!(?:(?!</?li\b).)*<a\b[^>]*href="https://download\.codebuddy\.cn/)(?<item>.*?)</li>"#],
                maxEntries: 40),
        ])
}
