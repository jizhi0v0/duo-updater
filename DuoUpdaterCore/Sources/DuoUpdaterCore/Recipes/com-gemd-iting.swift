import Foundation

enum com_gemd_iting {
    static let bundleID = "com.gemd.iting"
    private static let origin = #"\Ahttps://nativedl\.pcdn\.xmcdn\.com/"#
    private static let object = #"storages/[A-Za-z0-9_-]+/[A-Za-z0-9]+/[A-Za-z0-9]+/[A-Za-z0-9_-]+\.dmg"#
    private static let filename = #"\?ct=application/octet-stream&filename=Ximalaya_"#
    private static let version = #"[0-9]+\.[0-9]+\.[0-9]+"#
    private static let channel = #"_x64_c_99\z"#

    static let set = AppRecipeSet(
        family: "com-gemd-iting",
        probes: [
            // History: docs/app-audits/com-gemd-iting.md#历史与实测
            // The channel-99 Mac redirect pairs a universal DMG with an x64
            // filename. Resolve its object on the vendor's HTTPS storage host
            // instead of following the temporary peer delivery address.
            VendorProbeRecipe(
                bundleID: bundleID,
                url: URL(string: "https://www.ximalaya.com/down/lite/v2?client=mac&channelId=99")!,
                mode: .redirectFilename,
                versionPattern: origin + object + filename + "(\(version))" + channel,
                downloadURL: URL(string: "https://www.ximalaya.com/download"),
                install: VendorInstallSpec(
                    urlSource: .bodyPatternRelative(
                        origin + "(\(object))" + filename + version + channel,
                        base: URL(string: "https://fdfs.xmcdn.com/")!),
                    kind: .dmg),
                followRedirects: false),
        ])
}
