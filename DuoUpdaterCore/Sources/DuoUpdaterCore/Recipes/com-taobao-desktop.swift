import Foundation

enum com_taobao_desktop {
    private static let download = URL(string: "https://pc.taobao.com/")!

    static let set = AppRecipeSet(
        family: "com-taobao-desktop",
        probes: [
            // History: docs/app-audits/com-taobao-desktop.md#历史与实测
            // The Mac download button takes lastedVersion from the page
            // state and substitutes it into the architecture-specific URL.
            VendorProbeRecipe(
                bundleID: "com.taobao.desktop", url: download, mode: .responseBody,
                versionPattern: #""lastedVersion"\s*:\s*"([0-9]+(?:\.[0-9]+)+)""#,
                downloadURL: download,
                install: VendorInstallSpec(
                    urlSource: .versionTemplate(
                        "https://tblifecdn.taobao.com/taobaopc/shop/taobao-setup-darwin-arm64-{version}.dmg"),
                    kind: .dmg)),
        ])
}
