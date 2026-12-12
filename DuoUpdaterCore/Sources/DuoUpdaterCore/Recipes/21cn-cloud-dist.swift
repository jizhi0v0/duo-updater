import Foundation

enum cloud189 {
    static let bundleID = "21cn.cloud.dist"
    private static let manifest = URL(string: "https://cloud.189.cn/api/portal/listClients.action")!
    private static let mac = #""clientType"\s*:\s*"TELEMAC"\s*,\s*"clientVersion"\s*:\s*""#
    private static let version = #"[0-9]+(?:\.[0-9]+)+"#

    static let set = AppRecipeSet(
        family: "21cn-cloud-dist",
        probes: [
            VendorProbeRecipe(
                bundleID: bundleID,
                url: manifest,
                mode: .responseBody,
                versionPattern: #"\#(mac)(\#(version))""#,
                downloadURL: URL(string: "https://cloud.189.cn/web/static/download-client/index.html")),
        ],
        changelogs: [
            ChangelogRecipe(
                bundleID: bundleID,
                source: manifest,
                entryPattern: #"\#(mac)(?<version>\#(version))"[^{}]*?"upgradeTip"\s*:\s*"(?<body>[^"]+)""#,
                itemPatterns: [#"(?:^|\\[nr])(?<item>[^\\]+)"#],
                channel: .stable),
        ])
}
