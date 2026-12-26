import Foundation

enum com_baidu_inputmethod_BaiduIM {
    static let bundleID = "com.baidu.inputmethod.BaiduIM"

    static let set = AppRecipeSet(
        family: "com-baidu-inputmethod-BaiduIM",
        probes: [
            // The old platform redirect still names a 6.0 DMG. The Mac update
            // page's rolling ZIP has no version in its filename. Read the
            // nested input method's own version pair, never the installer’s.
            // No published SHA-256 for an interactive installer handoff.
            VendorProbeRecipe(
                bundleID: bundleID,
                url: URL(string: "https://srf.baidu.com/?c=j&e=pkg&path=/imeres/imeres/ime-res/guanwang/dl/online/BaiduIMInstaller.zip")!,
                mode: .redirectArchiveInfoPlist(
                    entry: "BaiduIMInstaller.app/Contents/Resources/BaiduIM.app/Contents/Info.plist",
                    marketingFromBuildPattern: #"\A([0-9]+\.[0-9]+)\.[0-9]+\.[0-9]+\z"#),
                versionPattern: #"\ABaiduIMInstaller\.zip\z"#,
                downloadURL: URL(string: "https://srf.baidu.com/input/mac.html")),
        ])
}
