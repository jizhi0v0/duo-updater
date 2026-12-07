import Foundation
import Testing
@testable import DuoUpdaterCore

@Test func chineseWPSOfficeBannerResolvesTheFullAppleSiliconDMG() async throws {
    let body = #"""
    <div class="btn_download download1" id="download1">
        <a href="https://package.mac.wpscdn.cn/mac_wps_pkg/wps_installer/WPS_Office_Installer.zip" onclick="_hmt.push(['_trackEvent', 'MAC官网', '点击', 'WPS Office for Mac']);"
           class="banner_btn downloadButton"
           id="downloadButton"
        >
            立即下载
        </a>
        <p class="banner_txt">
            12.1.30313/2026.12.02
        </p>
        <div class="download-desc">支持macOS X 10.13及以上</div>
    </div>
    """#
    let recipe = try #require(VendorProbeRegistry.recipes.first {
        $0.bundleID == "com.kingsoft.wpsoffice.mac"
    })
    let server = try RecipeVerificationTests.StubServer(body: body)
    defer { server.stop() }

    let outcome = await VendorProbeSource().probeDiagnostic(recipe.with(url: server.url))
    let remote = try #require(outcome.remote, "failure: \(String(describing: outcome.failure))")
    #expect(remote.shortVersion == "12.1.30313")
    #expect(remote.downloadURL?.absoluteString
        == "https://package.mac.wpscdn.cn/mac_wps_pkg/12.1.30313/WPS_Office_12.1.30313(30313)_arm64.dmg")

    func app(_ version: String, build: String) -> InstalledApp {
        InstalledApp(
            name: "WPS Office", bundleID: "com.kingsoft.wpsoffice.mac",
            shortVersion: version, buildVersion: build,
            path: URL(fileURLWithPath: "/Applications/wpsoffice.app"),
            isMASApp: false, sparkleFeedURL: nil)
    }
    #expect(UpdateChecker.evaluate(installed: app("12.1.29697", build: "29697"), remote: remote)
        == .updateAvailable(latest: "12.1.30313"))
    #expect(UpdateChecker.evaluate(installed: app("12.1.30313", build: "30313"), remote: remote)
        == .upToDate)
}
