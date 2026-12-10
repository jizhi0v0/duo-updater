import Foundation
import Testing

@testable import DuoUpdaterCore

struct MangoDiskGitHubRuleTests {
    private static func stableRule() throws -> GitHubReleaseRule {
        try #require(GitHubReleaseRegistry.rules.first {
            $0.bundleID == "app.mangodisk.desktop" && $0.channel == .stable
        })
    }

    @Test(arguments: ["v1.0.0", "v2.1.2", "v3.0.0", "v4.0.0"])
    func stableTagUsesBundleVersion(_ tag: String) throws {
        let rule = try Self.stableRule()
        #expect(VendorProbeRecipe.extractVersion(from: tag, pattern: rule.versionPattern) == String(tag.dropFirst()))
    }

    @Test(arguments: ["v4.0.0-rc.1", "v4.0.0-beta.1", "cli-v4.0.0"])
    func stableTagRejectsOtherTracks(_ tag: String) throws {
        let rule = try Self.stableRule()
        #expect(VendorProbeRecipe.extractVersion(from: tag, pattern: rule.versionPattern) == nil)
    }

    @Test func selectsDesktopDMGFromMixedPlatformRelease() throws {
        let rule = try Self.stableRule()
        let pattern = try #require(rule.installAssetPattern)
        let names = [
            "MangoDisk-3.0.0-macos-cli.tar.gz",
            "MangoDisk-3.0.0-linux-arm64.AppImage",
            "MangoDisk-3.0.0-windows.exe",
            "MangoDisk-3.0.0-macos.dmg",
        ]
        let base = try #require(URL(string: "https://github.com/harry0703/MangoDisk/releases/download/v3.0.0/"))
        let assets = names.map { (name: $0, url: base.appendingPathComponent($0), size: nil as Int64?) }

        let installer = GitHubReleaseRule.installableAsset(from: assets, matching: pattern, preferring: .arm64)
        #expect(installer?.url.lastPathComponent == "MangoDisk-3.0.0-macos.dmg")
        #expect(GitHubReleaseRule.installableAsset(
            from: Array(assets.dropLast()), matching: pattern, preferring: .arm64) == nil)
    }
}
