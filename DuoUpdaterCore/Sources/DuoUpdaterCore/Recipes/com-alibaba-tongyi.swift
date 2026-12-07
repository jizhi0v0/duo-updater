import Foundation

enum com_alibaba_tongyi {
    private static let mac = #"window\.HTML_GLOBAL_CONFIG\s*=\s*\{\s*"download"\s*:\s*\{[^{}]*?"mac"\s*:\s*""#
    private static let marketing = #"[0-9]+(?:\.[0-9]+){2}"#
    private static let prefix = #"https://qianwen-portal-cdn\.tongyi\.com/native/app/"#
        + marketing + #"/darwin/universal/qwenclient_setup_"#
    private static let buildSuffix = #"\.[0-9]+"#
    private static let extensionPattern = #"\.dmg"#

    static let set = AppRecipeSet(
        family: "com-alibaba-tongyi",
        probes: [
            // History: docs/app-audits/com-alibaba-tongyi.md#历史与实测
            // The download center's Mac field advertises the universal bundle.
            // Its filename carries the full CFBundleVersion after the setup prefix.
            VendorProbeRecipe(
                bundleID: "com.alibaba.tongyi",
                url: URL(string: "https://www.qianwen.com/download")!,
                mode: .responseBody,
                versionPattern: mac + prefix + "(" + marketing + buildSuffix + ")" + extensionPattern + #"""#,
                downloadURL: URL(string: "https://www.qianwen.com/download"),
                versionIsBuild: true,
                displayVersionPattern: mac + prefix + "(" + marketing + ")" + buildSuffix + extensionPattern + #"""#,
                install: VendorInstallSpec(
                    urlSource: .bodyPattern(mac + "(" + prefix + marketing + buildSuffix + extensionPattern + #")""#),
                    kind: .dmg)),
        ])
}
