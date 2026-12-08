import Foundation

enum com_tencent_tenvideo {
    private static let bundleID = "com.tencent.tenvideo"
    private static let endpoint = URL(string:
        "https://cache.wuji.qq.com/x/api/wuji_cache/object?appid=vqqcom&schemaid=downloadpage_config"
        + "&schemakey=5dbbd3491a7342ad9bd2ed9bc098484a&filter=isShow%3Dtrue")!
    private static let page = URL(string: "https://v.qq.com/download.html")!
    private static let macVersion = #""app"\s*:\s*"Mac"\s*,"#
        + #"\s*"name"\s*:\s*"Mac"\s*,\s*"title"\s*:\s*"[^"]+"\s*,\s*"version"\s*:\s*""#
    private static let version = #"[0-9]+(?:\.[0-9]+){2}"#
    private static let build = #"[0-9]+"#
    private static let withinObject = #"(?:[^{}"]|"(?:[^"\\]|\\.)*")*?"#
    private static let download = withinObject + #",\s*"downloadLink"\s*:\s*""#
    private static let prefix = #"https://dldir1\.qq\.com/qqtv/mac/TencentVideo"#
    private static let suffix = #"\.dmg(?:\?support_redirect=1)?"#
    private static let macArtifact = macVersion + version + "\"" + download

    static let set = AppRecipeSet(
        family: "com-tencent-tenvideo",
        probes: [
            // History: docs/app-audits/com-tencent-tenvideo.md#历史与实测
            // The Mac row's DMG filename gives both bundle versions. Derive
            // the comparison, display and install from that same artifact.
            VendorProbeRecipe(
                bundleID: bundleID, url: endpoint, mode: .responseBody,
                versionPattern: #"\#(macArtifact + prefix + version)\.(\#(build))\#(suffix)""#,
                downloadURL: page,
                changelogURL: page,
                versionIsBuild: true,
                displayVersionPattern: #"\#(macArtifact + prefix)(\#(version))\.\#(build + suffix)""#,
                publishedAtPattern: #"\#(macVersion + version)"\#(withinObject),\s*"updateDate"\s*:\s*"([^"]+)""#,
                install: VendorInstallSpec(
                    urlSource: .bodyPattern(#"\#(macArtifact)(\#(prefix + version)\.\#(build + suffix))""#),
                    kind: .dmg)),
        ],
        changelogs: [
            ChangelogRecipe(
                bundleID: bundleID, source: endpoint,
                entryPattern: #"\#(macVersion)(?<version>\#(version))""# + withinObject
                    + #",\s*"updateDate"\s*:\s*"(?<date>[0-9]{4}-[0-9]{2}-[0-9]{2})T[^"]*""# + withinObject
                    + #",\s*"versionDetail"\s*:\s*"(?<body>(?:[^"\\]|\\.)+)""#,
                itemPatterns: [#"(?<item>[^；]+)"#],
                mode: .json, maxEntries: 1),
        ])
}
