import Foundation

enum com_alibaba_DingTalkMac {
    private static let prefix =
        #"https://dtapp-pub\.dingtalk\.com/dingtalk-desktop/mac_dmg/Release/DingTalk_v"#
    private static let version = #"[0-9]+(?:\.[0-9]+){2}"#
    private static let suffix = #"-Installer_[0-9]+_universal\.dmg"#

    static let set = AppRecipeSet(
        family: "com-alibaba-DingTalkMac",
        probes: [
            // History: docs/app-audits/com-alibaba-DingTalkMac.md#历史与实测
            // Use the GET Location: the public entry point does not accept HEAD.
            // The DMG wraps a signed PKG, so use the package route and its checks.
            VendorProbeRecipe(
                bundleID: "com.alibaba.DingTalkMac",
                url: URL(string: "https://www.dingtalk.com/mac/d/")!,
                mode: .redirectFilename,
                versionPattern: #"\A\#(prefix)(\#(version))\#(suffix)\z"#,
                downloadURL: URL(string: "https://www.dingtalk.com/download"),
                install: VendorInstallSpec(
                    urlSource: .bodyPattern(#"\A(\#(prefix + version + suffix))\z"#),
                    kind: .pkg),
                followRedirects: false),
        ])
}
