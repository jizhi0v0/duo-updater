import Foundation

enum com_electron_lark {
    private static let link = #""MacOS_m1"\s*:\s*\{\s*"download_link"\s*:\s*""#
    private static let prefix = #"https://sf3-cn\.feishucdn\.com/obj/ee-appcenter/[0-9a-f]+/Feishu-darwin_arm64-"#
    private static let suffix = #"-signed\.dmg"#

    static let set = AppRecipeSet(
        family: "com-electron-lark",
        probes: [
            // History: docs/app-audits/com-electron-lark.md#历史与实测
            // The mainland download page publishes the Apple Silicon asset
            // separately from the Intel and international builds. Its filename
            // carries the version in the app's signed framework manifest.
            VendorProbeRecipe(
                bundleID: FeishuBuild.bundleID,
                url: URL(string: "https://www.feishu.cn/api/downloads")!,
                mode: .responseBody,
                versionPattern: link + prefix + "(" + FeishuBuild.versionPattern + ")" + suffix + #"""#,
                downloadURL: URL(string: "https://www.feishu.cn/download"),
                install: VendorInstallSpec(
                    urlSource: .bodyPattern(link + "(" + prefix + FeishuBuild.versionPattern + suffix + #")""#),
                    kind: .dmg),
                hostRequirement: .init(architectures: [.arm64])),
        ])
}
