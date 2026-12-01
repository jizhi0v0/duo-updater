import Foundation

enum com_quark_clouddrive_desktop {
    static let bundleID = "com.quark.clouddrive.desktop"
    private static let path = #"https://umcdn\.quark\.cn/download/[0-9]+/quarkclouddrivemac/pckk@app_downloader_fail_arm64/QuarkCloudDriveMac_V"#
    private static let version = #"[0-9]+(?:\.[0-9]+){3}"#
    private static let suffix = #"_mac_pf[0-9]+_\(zh-cn\)_abiarm64_\(Build[0-9]+\)\.dmg"#

    static let set = AppRecipeSet(
        family: "com-quark-clouddrive-desktop",
        probes: [
            // History: docs/app-audits/com-quark-clouddrive-desktop.md#历史与实测
            // The mini installer's fallback link redirects to the full arm64 app.
            // Read the version and artifact from the same Location header. The
            // filename's four-part version matches CFBundleShortVersionString.
            VendorProbeRecipe(
                bundleID: bundleID,
                url: URL(string: "https://download.quark.cn/download/quarkclouddrivemac"
                    + "?platform=mac&ch=pckk@app_downloader_fail_arm64")!,
                mode: .redirectFilename,
                versionPattern: #"\A\#(path)(\#(version))\#(suffix)\z"#,
                downloadURL: URL(string: "https://pan.quark.cn/"),
                install: VendorInstallSpec(
                    urlSource: .bodyPattern(#"\A(\#(path + version + suffix))\z"#),
                    kind: .dmg),
                followRedirects: false),
        ])
}
