import Foundation

enum com_alicloud_smartdrive {
    private static let downloadPage = URL(string: "https://www.alipan.com/download")!
    private static let field = #"\bapp_mac_arm64_download_link\s*:\s*'"#
    private static let prefix = #"https://cdn\.aliyundrive\.net/downloads/apps/desktop/aDrive-"#
    private static let version = #"[0-9]+(?:\.[0-9]+){2}"#
    private static let suffix = #"-arm64\.dmg"#

    static let set = AppRecipeSet(
        family: "com-alicloud-smartdrive",
        probes: [
            // History: docs/app-audits/com-alicloud-smartdrive.md#历史与实测
            // The download page names the Apple Silicon build in its own
            // configuration field, separate from the Intel and Windows assets.
            VendorProbeRecipe(
                bundleID: "com.alicloud.smartdrive",
                url: downloadPage,
                mode: .responseBody,
                versionPattern: field + prefix + "(" + version + ")" + suffix + "'",
                downloadURL: downloadPage,
                install: VendorInstallSpec(
                    urlSource: .bodyPattern(field + "(" + prefix + version + suffix + ")'"),
                    kind: .dmg,
                    requestHeaders: ["Referer": "https://www.alipan.com/download"]),
                hostRequirement: .init(architectures: [.arm64])),
        ])
}
