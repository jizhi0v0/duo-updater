import Foundation

enum com_mac123_mfy {
    static let bundleID = "com.mac123.mfy"
    private static let prefix = #"https://app\.123pan\.com/pc-pro/darwin/arm64/[0-9]+/123pan-"#
    private static let version = #"[0-9]+\.[0-9]+\.[0-9]+"#
    private static let suffix = #"-arm64\.dmg"#

    static let set = AppRecipeSet(
        family: "com-mac123-mfy",
        probes: [
            VendorProbeRecipe(
                bundleID: bundleID,
                url: URL(string: "https://api.123278.com/sapi/version/phone/show")!,
                mode: .responseBody,
                versionPattern: #""arm"\s*:\s*"\#(prefix)(\#(version))\#(suffix)""#,
                downloadURL: URL(string: "https://www.123pan.com/Downloadclient/"),
                install: VendorInstallSpec(
                    urlSource: .bodyPattern(#""arm"\s*:\s*"(\#(prefix + version + suffix))""#),
                    kind: .dmg),
                // Without the site's platform header this endpoint omits desktop packages.
                requestHeaders: ["platform": "web"],
                hostRequirement: .init(architectures: [.arm64])),
        ])
}
