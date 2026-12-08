import Foundation

enum com_kingsoft_wpsoffice_mac {
    static let bundleID = "com.kingsoft.wpsoffice.mac"
    private static let homepage = URL(string: "https://mac.wps.cn/")!
    private static let banner = #"<p class="banner_txt">\s*"#
    private static let end = #"/[0-9]{4}\.[0-9]{2}\.[0-9]{2}\s*</p>"#
    private static let version = banner + #"([0-9]+\.[0-9]+\.[0-9]+)"# + end
    private static let build = banner + #"[0-9]+\.[0-9]+\.([0-9]+)"# + end

    // History: docs/app-audits/com-kingsoft-wpsoffice-mac.md#历史与实测
    static let set = AppRecipeSet(
        family: "com-kingsoft-wpsoffice-mac",
        probes: [
            // The Chinese product page's download banner names the public release.
            // Its ZIP button is a bootstrapper. Build the full arm64 DMG URL from
            // that banner's marketing version and final (build) segment instead.
            // The international edition has its own bundle ID.
            VendorProbeRecipe(
                bundleID: bundleID,
                url: homepage,
                mode: .responseBody,
                versionPattern: version,
                downloadURL: homepage,
                changelogURL: URL(string: "https://jump.wps.cn/jumper/v1?code=macwpsweb_2019"),
                install: VendorInstallSpec(
                    urlSource: .bodyTemplate(
                        "https://package.mac.wpscdn.cn/mac_wps_pkg/{0}/WPS_Office_{0}({1})_arm64.dmg",
                        fields: [version, build]),
                    kind: .dmg),
                hostRequirement: .init(architectures: [.arm64])),
        ])
}
