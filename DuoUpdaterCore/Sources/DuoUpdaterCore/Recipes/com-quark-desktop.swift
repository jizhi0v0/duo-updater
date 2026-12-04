import Foundation

enum com_quark_desktop {
    static let bundleID = "com.quark.desktop"
    private static let path = #"https://umcdn\.quark\.cn/download/[0-9]+/quarkmac/pcquark@app_downloader_fail_arm64/QuarkMac_V"#
    private static let version = #"[0-9]+(?:\.[0-9]+){3}"#
    private static let suffix = #"_mac_pf[0-9]+_\(zh-cn\)_abiarm64_\(Build[0-9]+\)\.dmg"#

    static let set = AppRecipeSet(
        family: "com-quark-desktop",
        probes: [
            // History: docs/app-audits/com-quark-desktop.md#历史与实测
            // The online installer's Apple Silicon fallback points to the full stable DMG.
            // Read the version and package URL from the same Location header.
            VendorProbeRecipe(
                bundleID: bundleID,
                url: URL(string: "https://download.quark.cn/download/quarkmac"
                    + "?platform=mac&ch=pcquark@app_downloader_fail_arm64")!,
                mode: .redirectFilename,
                versionPattern: #"\A\#(path)(\#(version))\#(suffix)\z"#,
                downloadURL: URL(string: "https://www.quark.cn/"),
                install: VendorInstallSpec(
                    urlSource: .bodyPattern(#"\A(\#(path + version + suffix))\z"#),
                    kind: .dmg),
                followRedirects: false,
                hostRequirement: .init(architectures: [.arm64])),
        ])
}
