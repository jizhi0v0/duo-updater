import Foundation

enum com_tencent_yuanbao {
    private static let macField = #""pcDownloadUrl"\s*:\s*\{[^{}]*?"mac"\s*:\s*"#
    private static let prefix =
        #"https://cdn-hybrid-prod\.hunyuan\.tencent\.com/Desktop/official/[a-f0-9]{32}/yuanbao_"#
    private static let marketing = #"[0-9]+(?:\.[0-9]+){2}"#
    private static let suffix = #"\.[0-9]+_universal\.dmg"#

    static let set = AppRecipeSet(
        family: "com-tencent-yuanbao",
        probes: [
            // History: docs/app-audits/com-tencent-yuanbao.md#历史与实测
            // Compare the bundle's three-part marketing version. The final
            // filename segment is a build number that can decrease between releases.
            VendorProbeRecipe(
                bundleID: "com.tencent.yuanbao",
                url: URL(string: "https://yuanbao.tencent.com/api/info/public/general")!,
                mode: .responseBody,
                versionPattern: #"\#(macField)"\#(prefix)(\#(marketing))\#(suffix)""#,
                downloadURL: URL(string: "https://yuanbao.tencent.com/"),
                install: VendorInstallSpec(
                    urlSource: .bodyPattern(#"\#(macField)"(\#(prefix + marketing + suffix))""#),
                    kind: .dmg)),
        ])
}
