import Foundation
import Testing

@testable import DuoUpdaterCore

struct ChineseDeveloperToolsGitHubTests {
    @Test(arguments: [
        ("io.liriliri.aya", "AYA-1.14.2-mac-arm64.dmg"),
        ("io.liriliri.echo", "ECHO-1.0.1-mac-arm64.dmg"),
        ("io.liriliri.rem", "REM-1.5.0-mac-arm64.dmg"),
        ("io.liriliri.tinker", "TINKER-3.7.0-mac-arm64.dmg"),
        ("xyz.yetone.apps.openai-translator", "NextAI.Translator_0.6.84_aarch64.dmg"),
    ])
    func desktopReleasesSelectOnlyTheirOwnArmInstaller(bundleID: String, file: String) throws {
        let rule = try #require(GitHubReleaseRegistry.rules.first {
            $0.bundleID == bundleID && $0.channel == .stable
        })
        for tag in ["v1.2", "v5.0.0"] {
            #expect(VendorProbeRecipe.extractVersion(from: tag, pattern: rule.versionPattern) == String(tag.dropFirst()))
        }
        for tag in ["v5.0.0-beta.1", "v5.0.0-rc", "cli-v5.0.0"] {
            #expect(VendorProbeRecipe.extractVersion(from: tag, pattern: rule.versionPattern) == nil)
        }
        let pattern = try #require(rule.installAssetPattern)
        let decoys = [
            file.replacingOccurrences(of: "arm64", with: "x64")
                .replacingOccurrences(of: "aarch64", with: "x64"),
            file + ".blockmap", "Other-1.0.0-mac-arm64.dmg",
            "NextAI.Translator_aarch64.app.tar.gz", "AYA-1.14.2-win-arm64.exe",
        ]
        let base = try #require(URL(string: "https://github.com/\(rule.slug)/releases/download/"))
        let assets = (decoys + [file]).map { (name: $0, url: base.appendingPathComponent($0), size: nil as Int64?) }
        #expect(GitHubReleaseRule.installableAsset(
            from: assets, matching: pattern, preferring: .arm64)?.url.lastPathComponent == file)
        #expect(GitHubReleaseRule.installableAsset(
            from: Array(assets.dropLast()), matching: pattern, preferring: .arm64) == nil)
    }

    @Test(arguments: ["aya", "echo", "rem"])
    func earlyElectronCopiesGetTheReleaseWithoutAnIdentitySwap(_ app: String) throws {
        let legacy = try #require(GitHubReleaseRegistry.rules.first { $0.bundleID == "com.electron." + app })
        let current = try #require(GitHubReleaseRegistry.rules.first { $0.bundleID == "io.liriliri." + app })
        #expect(legacy.slug == current.slug)
        #expect(legacy.recipeID != current.recipeID)
        #expect(legacy.installAssetPattern == nil)
        #expect(VendorProbeRecipe.extractVersion(from: "v2.0.0", pattern: legacy.versionPattern) == "2.0.0")
    }
}
