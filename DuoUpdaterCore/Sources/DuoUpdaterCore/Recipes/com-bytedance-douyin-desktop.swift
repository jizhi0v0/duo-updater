import Foundation

enum com_bytedance_douyin_desktop {
    private static let version = #"[0-9]+(?:\.[0-9]+){2}"#
    private static let prefix =
        #"https://www\.douyin\.com/download/pc/obj/douyin-pc-web/douyin-pc-client/[0-9]+/releases/[0-9]+/"#
        + version + #"/darwin-universal/douyin-v"#
    private static let suffix = #"-darwin-universal\.dmg"#
    private static let macDownloadButton = #""[^>]*\bdownload="douyin-v"# + version
        + #"-darwin-universal-wid-\.dmg""#

    static let set = AppRecipeSet(
        family: "com-bytedance-douyin-desktop",
        probes: [
            // History: docs/app-audits/com-bytedance-douyin-desktop.md#历史与实测
            // Read the Mac download button. The page's serialized state also
            // includes historical builds and packages for other platforms.
            VendorProbeRecipe(
                bundleID: "com.bytedance.douyin.desktop",
                url: URL(string: "https://www.douyin.com/downloadpage")!,
                mode: .responseBody,
                versionPattern: #"<a href="\#(prefix)(\#(version))\#(suffix + macDownloadButton)"#,
                downloadURL: URL(string: "https://www.douyin.com/downloadpage"),
                install: VendorInstallSpec(
                    urlSource: .bodyPattern(#"<a href="(\#(prefix + version + suffix))\#(macDownloadButton)"#),
                    kind: .dmg)),
        ])
}
