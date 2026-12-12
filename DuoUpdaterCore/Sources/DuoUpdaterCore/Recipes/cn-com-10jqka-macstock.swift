import Foundation

enum cn_com_10jqka_macstock {
    private static let path = #"https://sp\.thsi\.cn/staticS3/mobileweb-upload-static-server\.file/app_6/downloadcenter/ThsMac"#
    private static let version = #"[0-9]+(?:\.[0-9]+){2}"#

    static let set = AppRecipeSet(
        family: "cn-com-10jqka-macstock",
        probes: [
            // History: docs/app-audits/cn-com-10jqka-macstock.md#历史与实测
            VendorProbeRecipe(
                bundleID: "cn.com.10jqka.macstock",
                url: URL(string: "https://download.10jqka.com.cn/index/download/id/113/")!,
                mode: .redirectFilename,
                versionPattern: #"\A\#(path)(\#(version))\.dmg\z"#,
                downloadURL: URL(string: "https://download.10jqka.com.cn/ths/mac/"),
                install: VendorInstallSpec(
                    urlSource: .bodyPattern(#"\A(\#(path + version)\.dmg)\z"#),
                    kind: .dmg),
                followRedirects: false),
        ])
}
