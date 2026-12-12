import Foundation

enum com_cmic_mcloudformacosv2 {
    static let bundleID = "com.cmic.mcloudForMacOSV2"
    private static let prefix = #"https://yun\.mcloud\.139\.com/mCloudPc/macV[0-9]+/mCloud-"#
    private static let version = #"[0-9]+\.[0-9]+\.[0-9]+"#
    private static let suffix = #"-[0-9]+-arm\.dmg"#

    // The public download page lists both Mac packages. The in-app version
    // API returns the Intel link even for an Apple Silicon request.
    static let set = AppRecipeSet(
        family: "com-cmic-mcloudformacosv2",
        probes: [
            VendorProbeRecipe(
                bundleID: bundleID,
                url: URL(string: "https://yun.139.com/platformInfo/advertapi/adv-filter/adv-filter/AdInfoFilter/getAdInfos")!,
                mode: .responseBody,
                versionPattern: prefix + "(" + version + ")" + suffix,
                downloadURL: URL(string: "https://yun.139.com/w/#/client?type=mac"),
                install: VendorInstallSpec(
                    urlSource: .bodyPattern("(" + prefix + version + suffix + ")"),
                    kind: .dmg),
                requestBody: .init(json: #"{"adpostid":2016,"client":"web","channel":"10000034"}"#),
                hostRequirement: .init(architectures: [.arm64])),
        ])
}
