import Foundation

enum com_bilibili_bilibilipc {
    private static let bundleID = "com.bilibili.bilibiliPC"
    private static let manifest = URL(string: "https://api.bilibili.com/x/elec-frontend/update/latest-mac.yml")!
    private static let version = #"[0-9]+(?:\.[0-9]+)+"#
    private static let dmgEntry = #"^[ \t]+-[ \t]+url:[ \t]+bilibili-v"#
    private static let digestField = #"\.dmg[ \t]*\r?\n[ \t]+sha512:[ \t]+"#
    private static let digest = #"[A-Za-z0-9+/]{86}=="#

    // History: docs/app-audits/com-bilibili-bilibilipc.md#历史与实测
    static let set = AppRecipeSet(
        family: "com-bilibili-bilibilipc",
        probes: [
            // The bundle's Electron feed gives the Mac version and per-file hashes.
            // Its relative file paths redirect to missing CDN keys. The official
            // download center serves the same universal DMG at a rolling URL.
            // Require the advertised version's DMG hash so a CDN lag or republish
            // cannot install different bytes. The ZIP hash covers a separate asset.
            VendorProbeRecipe(
                bundleID: bundleID,
                url: manifest,
                mode: .responseBody,
                versionPattern: #"(?ms)\Aversion:[ \t]+(\#(version))[ \t]*\r?$.*?\#(dmgEntry)\1\#(digestField)\#(digest)[ \t]*\r?$"#,
                downloadURL: URL(string: "https://app.bilibili.com/"),
                publishedAtPattern: #"(?m)^releaseDate:[ \t]+'([^'\r\n]+)'"#,
                install: VendorInstallSpec(
                    urlSource: .fixed(
                        URL(string: "https://dl.hdslb.com/mobile/fixed/pc_electron_mac/bili_mac.dmg")!),
                    kind: .dmg,
                    checksumPattern: #"(?m)\#(dmgEntry)\#(version)\#(digestField)(\#(digest))[ \t]*\r?$"#)),
        ],
        changelogs: [
            // The vendor puts the current Mac release's notes under a YAML
            // block scalar named `news`. Top-level updater metadata ends the block.
            ChangelogRecipe(
                bundleID: bundleID,
                source: manifest,
                entryPattern: #"(?m)\Aversion:[ \t]+(?<version>\#(version))[ \t]*\r?$.*?^releaseDate:[ \t]+'(?<date>[0-9]{4}-[0-9]{2}-[0-9]{2})T[^'\r\n]+'[ \t]*\r?$.*?^news:[ \t]+\|[ \t]*\r?\n(?<body>(?:[ \t]+[^\r\n]+(?:\r?\n|\z))+)"#,
                itemPatterns: [#"(?m)^[ \t]+(?<item>[^\r\n]+)"#],
                channel: .stable),
        ])
}
