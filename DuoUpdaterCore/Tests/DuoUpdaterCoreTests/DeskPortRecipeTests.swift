import Foundation
import Testing
@testable import DuoUpdaterCore

@Suite struct DeskPortRecipeTests {
    @Test func directDownloadsFollowStableGitHubAndSelectTheArm64Zip() throws {
        let rule = try #require(GitHubReleaseRegistry.rules.first {
            $0.bundleID == "io.github.keithxc.DeskPort"
        })
        #expect(rule.channel == .stable)
        #expect(!rule.usePrereleases)
        #expect(rule.recipeID == "github:keithxc/deskport:stable")
        #expect(rule.installerKind == .zip)
        #expect(rule.installTrust == .developerID)
        #expect(VendorProbeRecipe.extractVersion(from: "v0.1.1", pattern: rule.versionPattern) == "0.1.1")
        #expect(VendorProbeRecipe.extractVersion(from: "v3.0.0", pattern: rule.versionPattern) == "3.0.0")
        #expect(VendorProbeRecipe.extractVersion(from: "v0.7.2-rc.1", pattern: rule.versionPattern) == nil)
        #expect(VendorProbeRecipe.extractVersion(from: "build-deps-2026.10", pattern: rule.versionPattern) == nil)

        let macZip = "DeskPort-2.9.4-macos-arm64.zip"
        let assets = [
            "DeskPort-2.9.4-macos-arm64.dmg",
            "DeskPort-2.9.4-windows-x64-portable-full.zip",
            "DeskPort-2.9.4-linux-x86_64.tar.gz",
            macZip,
        ].map { name in
            (name: name, url: URL(fileURLWithPath: "/tmp/\(name)"), size: Int64(1) as Int64?)
        }
        let pattern = try #require(rule.installAssetPattern)
        let installer = GitHubReleaseRule.installableAsset(from: assets, matching: pattern, preferring: .arm64)
        #expect(installer?.url.lastPathComponent == macZip)
        #expect(assets.filter { $0.name.range(of: pattern, options: .regularExpression) != nil }.map(\.name) == [macZip])
        #expect("DeskPort-0.7.4-macos-arm64-r2.zip".range(of: pattern, options: .regularExpression) != nil)
    }
}
