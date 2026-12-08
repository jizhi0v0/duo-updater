import Foundation

enum net_qihoo_360browser {
    private static let page = URL(string: "https://browser.360.cn/ee/mac/index.html")!

    static let set = AppRecipeSet(
        family: "net-qihoo-360browser",
        probes: [
            // History: docs/app-audits/net-qihoo-360browser.md#历史与实测
            // Follow the Apple Silicon package for 16.x copies only. The same
            // bundle ID is also used by the separately published Flash line.
            // The PKG postinstall attempts to edit the user's TCC database.
            VendorProbeRecipe(
                bundleID: "net.qihoo.360browser", url: page, mode: .responseBody,
                versionPattern: #"href="https://sedl\.360tpcdn\.com/cse/360Browser_for_mac_arm_([0-9]+(?:\.[0-9]+){3})\.pkg""#,
                downloadURL: page,
                installedVersionPattern: #"\A16\.[0-9]+(?:\.[0-9]+){2}\z"#),
        ])
}
