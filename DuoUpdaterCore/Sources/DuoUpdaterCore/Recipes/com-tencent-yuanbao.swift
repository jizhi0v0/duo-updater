import Foundation

enum com_tencent_yuanbao {
    static let bundleID = "com.tencent.yuanbao"
    private static let macField = #""pcDownloadUrl"\s*:\s*\{[^{}]*?"mac"\s*:\s*"#
    private static let prefix =
        #"https://cdn-hybrid-prod\.hunyuan\.tencent\.com/Desktop/official/[a-f0-9]{32}/yuanbao_"#
    private static let marketing = #"[0-9]+(?:\.[0-9]+){2}"#
    private static let build = #"[0-9]+"#
    private static let suffix = #"_universal\.dmg"#

    static let set = AppRecipeSet(
        family: "com-tencent-yuanbao",
        probes: [
            // History: docs/app-audits/com-tencent-yuanbao.md#历史与实测
            // The filename carries both Info.plist versions. The build can
            // decrease between product releases and distinguishes repackages.
            VendorProbeRecipe(
                bundleID: bundleID,
                url: URL(string: "https://yuanbao.tencent.com/api/info/public/general")!,
                mode: .responseBody,
                versionPattern: #"\#(macField)"\#(prefix + marketing)\.(\#(build))\#(suffix)""#,
                downloadURL: URL(string: "https://yuanbao.tencent.com/"),
                versionIsBuild: true,
                displayVersionPattern: #"\#(macField)"\#(prefix)(\#(marketing))\.\#(build + suffix)""#,
                install: VendorInstallSpec(
                    urlSource: .bodyPattern(#"\#(macField)"(\#(prefix + marketing)\.\#(build + suffix))""#),
                    kind: .dmg)),
        ])
}
