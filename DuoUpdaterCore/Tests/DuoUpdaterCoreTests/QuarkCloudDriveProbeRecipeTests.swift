import Foundation
import Testing
@testable import DuoUpdaterCore

@Suite struct QuarkCloudDriveProbeRecipeTests {
    private static let location =
        "https://umcdn.quark.cn/download/37213/quarkclouddrivemac/pckk@app_downloader_fail_arm64/"
        + "QuarkCloudDriveMac_V7.5.5.832_mac_pf30003_(zh-cn)_abiarm64_(Build3312174).dmg"

    @Test func readsTheVersionAndDownloadFromTheSameRedirect() throws {
        let recipe = try #require(VendorProbeRegistry.recipes.first {
            $0.bundleID == "com.quark.clouddrive.desktop"
        })
        let install = try #require(recipe.install)
        guard case .redirectFilename = recipe.mode,
              case .bodyPattern(let downloadPattern) = install.urlSource else {
            Issue.record("Expected a filename probe with the redirect's install URL")
            return
        }
        #expect(!recipe.followRedirects)
        #expect(install.kind == .dmg)
        let version = try #require(VendorProbeRecipe.extractVersion(
            from: Self.location, pattern: recipe.versionPattern))
        #expect(version == "7.5.5.832")
        #expect(VendorProbeRecipe.extractVersion(
            from: Self.location, pattern: downloadPattern) == Self.location)
        let url = try #require(URL(string: Self.location))
        let remote = VendorProbeSource.makeRemoteVersion(
            recipe: recipe, version: version, install: install,
            plan: (url, nil), resolvedDownload: url)
        #expect(remote.requiresExactPackageVersion)

        let unrelated = [
            Self.location.replacingOccurrences(of: "_abiarm64_", with: "_releasemini_"),
            Self.location.replacingOccurrences(of: "_abiarm64_", with: "_abix64_"),
            Self.location.replacingOccurrences(of: "QuarkCloudDriveMac_V", with: "QuarkMac_V"),
            Self.location.replacingOccurrences(of: "umcdn.quark.cn", with: "example.com"),
        ]
        for location in unrelated {
            #expect(VendorProbeRecipe.extractVersion(from: location, pattern: recipe.versionPattern) == nil)
            #expect(VendorProbeRecipe.extractVersion(from: location, pattern: downloadPattern) == nil)
        }
    }
}
