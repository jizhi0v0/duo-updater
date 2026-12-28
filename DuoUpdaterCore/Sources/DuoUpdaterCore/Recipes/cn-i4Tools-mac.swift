import Foundation

enum cn_i4Tools_mac {
    static let set = AppRecipeSet(
        family: "cn-i4Tools-mac",
        probes: [
            // History: docs/app-audits/cn-i4Tools-mac.md#历史与实测
            // The official Apple Silicon download button reuses its short URL.
            // Its Location header carries the full bundle marketing version.
            // Detection only. The DMG encloses an unsigned installer package.
            VendorProbeRecipe(
                bundleID: "cn.i4Tools.mac",
                url: URL(string: "https://url.i4.cn/FFRBr2aa")!,
                mode: .redirectFilename,
                versionPattern: #"\Ahttps://d-updater2?\.i4\.cn/i4tools9/download/macos/arm64/i4Tools_v([0-9]+\.[0-9]+\.[0-9]+)_arm64\.dmg\z"#,
                downloadURL: URL(string: "https://www.i4.cn/install"),
                followRedirects: false),
        ])
}
