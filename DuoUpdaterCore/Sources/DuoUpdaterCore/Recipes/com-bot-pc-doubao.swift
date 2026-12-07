import Foundation

enum com_bot_pc_doubao {
    private static let bundleID = "com.bot.pc.doubao"
    private static let feedURL = URL(string: "https://www.doubao.com/service/settings/v3/?device_platform=web&brand=doubao&aid=582465")!
    private static let versionField = #""saman_update_address"\s*:\s*\{\s*"version"\s*:\s*""#
    private static let version = #"[0-9]+(?:\.[0-9]+)+"#
    private static let stringContents = #"(?:[^"\\]|\\.)"#
    private static let withinObject = #"(?:[^{}"]|""# + stringContents + #"*")*?"#

    static let set = AppRecipeSet(
        family: "com-bot-pc-doubao",
        probes: [
            // History: docs/app-audits/com-bot-pc-doubao.md#历史与实测
            // The public Mac download settings also list Windows installers,
            // whose filenames may carry a different release. Require the
            // advertised Apple Silicon DMG to name this object's version in
            // both its directory and filename before offering the update.
            VendorProbeRecipe(
                bundleID: bundleID,
                url: feedURL,
                mode: .responseBody,
                versionPattern: versionField + "(" + version + #")"(?="# + withinObject
                    + #",\s*"mac_arm64_url"\s*:\s*"https://lf-flow-web-cdn\.doubao\.com/obj/flow-doubao/doubao_pc/\1/Doubao_Arm64_\1\.dmg")"#,
                downloadURL: URL(string: "https://www.doubao.com/download/desktop"),
                install: VendorInstallSpec(
                    urlSource: .versionTemplate(
                        "https://lf-flow-web-cdn.doubao.com/obj/flow-doubao/doubao_pc/{version}/Doubao_Arm64_{version}.dmg"),
                    kind: .dmg),
                hostRequirement: .init(architectures: [.arm64])),
        ],
        changelogs: [
            // The download settings publish one release note for the current
            // version, without a date or a history.
            ChangelogRecipe(
                bundleID: bundleID,
                source: feedURL,
                entryPattern: versionField + "(?<version>" + version + #")""# + withinObject
                    + #",\s*"release_note"\s*:\s*"(?<body>"# + stringContents + #"+)""#,
                itemPatterns: [#"(?<item>.+)"#],
                mode: .json,
                maxEntries: 1),
        ])
}
