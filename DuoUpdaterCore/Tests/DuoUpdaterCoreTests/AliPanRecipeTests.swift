import Testing
@testable import DuoUpdaterCore

struct AliPanRecipeTests {
    @Test func downloadPageSelectsItsAppleSiliconPackage() throws {
        let body = #"""
        app_windows_download_link: 'https://cdn.aliyundrive.net/downloads/apps/desktop/aDrive-6.9.3.exe',
        app_mac_download_link: 'https://cdn.aliyundrive.net/downloads/apps/desktop/aDrive-6.9.3.dmg',
        app_mac_arm64_download_link: 'https://cdn.aliyundrive.net/downloads/apps/desktop/aDrive-6.9.3-arm64.dmg',
        """#
        let probe = try #require(com_alicloud_smartdrive.set.probes.first)
        #expect(VendorProbeRecipe.extractVersion(from: body, pattern: probe.versionPattern) == "6.9.3")
        guard case .bodyPattern(let pattern) = try #require(probe.install).urlSource else {
            Issue.record("Expected the Apple Silicon URL from the download page")
            return
        }
        #expect(VendorProbeRecipe.extractVersion(from: body, pattern: pattern)
                == "https://cdn.aliyundrive.net/downloads/apps/desktop/aDrive-6.9.3-arm64.dmg")
    }
}
