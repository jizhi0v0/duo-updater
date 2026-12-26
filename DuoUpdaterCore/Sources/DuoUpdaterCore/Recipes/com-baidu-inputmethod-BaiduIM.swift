import Foundation

enum com_baidu_inputmethod_BaiduIM {
    static let bundleID = "com.baidu.inputmethod.BaiduIM"

    static let set = AppRecipeSet(
        family: "com-baidu-inputmethod-BaiduIM",
        probes: [
            // The installed input method reports 6.0 for a 6.0.3.66 build.
            // The interactive installer lacks the SHA-256 required for handoff.
            // Both CDN hosts put the build before the distribution suffix.
            // The auth_key query on signed redirects is separate from the filename.
            VendorProbeRecipe(
                bundleID: bundleID,
                url: URL(string: "https://srf.baidu.com/?c=j&e=d&platform=mac")!,
                mode: .redirectFilename,
                versionPattern: #"\Ahttps://imeres(?:vrf)?\.baidu\.com/mac/baiduinput_mac_v([0-9]+(?:\.[0-9]+){3})_[A-Za-z0-9]+\.dmg(?:\?auth_key=[A-Za-z0-9-]+)?\z"#,
                downloadURL: URL(string: "https://srf.baidu.com/input/mac.html"),
                versionIsBuild: true,
                followRedirects: false),
        ])
}
