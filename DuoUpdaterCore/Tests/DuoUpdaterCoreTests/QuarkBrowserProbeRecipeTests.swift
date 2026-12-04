import Foundation
import Testing
@testable import DuoUpdaterCore

@Suite struct QuarkBrowserProbeRecipeTests {
    private static let location =
        "https://umcdn.quark.cn/download/37214/quarkmac/pcquark@app_downloader_fail_arm64/"
        + "QuarkMac_V7.5.5.1078_mac_pf30004_(zh-cn)_abiarm64_(Build3317042).dmg"

    @Test func readsStableVersionAndFullPackageFromOneRedirect() throws {
        let recipe = try #require(VendorProbeRegistry.recipes.first {
            $0.bundleID == "com.quark.desktop"
        })
        let install = try #require(recipe.install)
        guard case .redirectFilename = recipe.mode,
              case .bodyPattern(let downloadPattern) = install.urlSource else {
            Issue.record("Expected a filename probe with the redirect's install URL")
            return
        }
        #expect(recipe.recipeID == "vendor:com.quark.desktop:stable")
        #expect(!recipe.followRedirects)
        #expect(install.kind == .dmg)
        let version = try #require(VendorProbeRecipe.extractVersion(
            from: Self.location, pattern: recipe.versionPattern))
        #expect(version == "7.5.5.1078")
        #expect(VendorProbeRecipe.extractVersion(
            from: Self.location, pattern: downloadPattern) == Self.location)
        let url = try #require(URL(string: Self.location))
        let remote = VendorProbeSource.makeRemoteVersion(
            recipe: recipe, version: version, install: install,
            plan: (url, nil), resolvedDownload: url)
        #expect(remote.requiresExactPackageVersion)

        let unrelated = [
            Self.location.replacingOccurrences(of: "pcquark@app_downloader_fail_arm64", with: "pcquark@store_guanwang_zx")
                .replacingOccurrences(of: "_abiarm64_", with: "_releasemini_"),
            Self.location.replacingOccurrences(of: "fail_arm64", with: "fail_x64")
                .replacingOccurrences(of: "_abiarm64_", with: "_abix64_"),
            Self.location.replacingOccurrences(of: "quarkmac/pcquark", with: "quarkclouddrivemac/pckk")
                .replacingOccurrences(of: "QuarkMac_V", with: "QuarkCloudDriveMac_V"),
            Self.location.replacingOccurrences(of: "umcdn.quark.cn", with: "example.com"),
        ]
        for location in unrelated {
            #expect(VendorProbeRecipe.extractVersion(from: location, pattern: recipe.versionPattern) == nil)
            #expect(VendorProbeRecipe.extractVersion(from: location, pattern: downloadPattern) == nil)
        }
    }

    @Test func stableRecipeRequiresTheBundleToDeclareStable() {
        #expect(ChannelBinding.resolve(bundleID: "com.quark.desktop",
                                       bundleStrings: ["updatech": "stable"])?.channel == .stable)
        #expect(ChannelBinding.resolve(bundleID: "com.quark.desktop",
                                       bundleStrings: ["updatech": "beta"])?.channel == .undetermined)
        #expect(ChannelBinding.resolve(bundleID: "com.quark.desktop")?.channel == .undetermined)
        #expect(ChannelBinding.resolve(bundleID: "com.quark.clouddrive.desktop",
                                       bundleStrings: ["updatech": "stable"]) == nil)
    }

    @Test func unavailableBlockingReadsCannotDropTheBundleChannel() {
        let bounded = BoundedBlockingWork(label: "test")
        bounded.mark("com.quark.desktop", stuck: true)
        #expect(ChannelBinding.resolve(bundleID: "com.quark.desktop",
                                       bundleStrings: ["updatech": "stable"],
                                       bounded: bounded)?.channel == .stable)
        #expect(ChannelBinding.resolve(bundleID: "com.quark.desktop",
                                       bundleStrings: ["updatech": "beta"],
                                       bounded: bounded)?.channel == .undetermined)
    }
}
