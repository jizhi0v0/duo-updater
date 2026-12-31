import Foundation

enum com_baidu_inputmethod_BaiduIM {
    static let bundleID = "com.baidu.inputmethod.BaiduIM"

    static let archiveURL = URL(string: "https://srf.baidu.com/?c=j&e=pkg&path=/imeres/imeres/ime-res/guanwang/dl/online/BaiduIMInstaller.zip")!
    static let payloadPath = "Contents/Resources/BaiduIM.app"
    private static let marketingPattern = #"\A([0-9]+\.[0-9]+)\.[0-9]+\.[0-9]+\z"#

    static func validVersion(short: String?, build: String?) -> Bool {
        guard let short, let build else { return false }
        return VendorProbeRecipe.extractVersion(from: build, pattern: marketingPattern) == short
    }

    static func isEligible(_ app: InstalledApp) -> Bool {
        app.bundleID == bundleID && InputMethodHandoff.isSystemCopy(app.path, method: .baidu)
            && validVersion(short: app.shortVersion, build: app.buildVersion)
    }

    static let set = AppRecipeSet(
        family: "com-baidu-inputmethod-BaiduIM",
        probes: [
            // The old platform redirect still names a 6.0 DMG. The Mac update
            // page's rolling ZIP has no version in its filename. Read the
            // nested input method's own version pair, never the installer’s.
            // Fetch the public ZIP again at install time. Its redirect expires.
            VendorProbeRecipe(
                bundleID: bundleID,
                url: archiveURL,
                mode: .redirectArchiveInfoPlist(
                    entry: "BaiduIMInstaller.app/Contents/Resources/BaiduIM.app/Contents/Info.plist",
                    marketingFromBuildPattern: marketingPattern),
                versionPattern: #"\ABaiduIMInstaller\.zip\z"#,
                downloadURL: URL(string: "https://srf.baidu.com/input/mac.html"),
                install: VendorInstallSpec(
                    urlSource: .fixed(archiveURL),
                    kind: .zip,
                    nestedArchivePath: payloadPath)),
        ])
}
