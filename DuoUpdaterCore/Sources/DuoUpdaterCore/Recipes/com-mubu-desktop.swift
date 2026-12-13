import Foundation

enum com_mubu_desktop {
    static let set = AppRecipeSet(
        family: "com-mubu-desktop",
        probes: [
            // History: docs/app-audits/com-mubu-desktop.md#历史与实测
            // The bundle's generic Electron base serves the website. The
            // desktop API publishes a separate Mac version beside Windows.
            VendorProbeRecipe(
                bundleID: "com.mubu.desktop",
                url: URL(string: "https://api2.mubu.com/v3/api/desktop_client/latest_version")!,
                mode: .responseBody,
                versionPattern: #""data"\s*:\s*\{[^{}]*?"mac"\s*:\s*"([0-9]+(?:\.[0-9]+){2})""#,
                downloadURL: URL(string: "https://mubu.com/apps"),
                changelogURL: URL(string: "https://mubu.com/doc/d5501245199"),
                install: VendorInstallSpec(
                    urlSource: .versionTemplate(
                        "https://assets.mubu.com/client/{version}/Mubu-{version}-arm64.dmg"),
                    kind: .dmg),
                hostRequirement: .init(architectures: [.arm64])),
        ])
}
