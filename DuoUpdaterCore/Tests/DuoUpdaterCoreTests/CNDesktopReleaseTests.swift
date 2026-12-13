import Foundation
import Testing

@testable import DuoUpdaterCore

struct CNDesktopReleaseTests {
    @Test(arguments: [
        ("app.noda.mac", "Noda-0.1.7-arm64.dmg"),
        ("com.kuingsmile.piclist", "PicList-3.7.0-arm64.dmg"),
    ])
    func chooseTheMacApplication(bundleID: String, installer: String) throws {
        let rule = try #require(GitHubReleaseRegistry.rules.first {
            $0.bundleID == bundleID && $0.channel == .stable
        })
        let pattern = try #require(rule.installAssetPattern)
        let base = try #require(URL(string: "https://github.com/\(rule.slug)/releases/download/"))
        let names = [
            installer.replacingOccurrences(of: "arm64", with: "x64"),
            installer + ".blockmap", "PicList-Setup-3.7.0-arm64-portable.7z",
            "PicGo-2.5.0-arm64.dmg", installer,
        ]
        let assets = names.map { (name: $0, url: base.appendingPathComponent($0), size: nil as Int64?) }
        #expect(GitHubReleaseRule.installableAsset(
            from: assets, matching: pattern, preferring: .arm64)?.url.lastPathComponent == installer)
        #expect(GitHubReleaseRule.installableAsset(
            from: Array(assets.dropLast()), matching: pattern, preferring: .arm64) == nil)
        #expect(VendorProbeRecipe.extractVersion(from: "v1.2.3", pattern: rule.versionPattern) == "1.2.3")
        #expect(VendorProbeRecipe.extractVersion(from: "v1.2.3-beta.1", pattern: rule.versionPattern) == nil)
    }

    @Test(arguments: [("ai.qiaomu.rockshot", "2.9.11"), ("com.strokemouse.app", "0.0.42")])
    func macReleaseNotesExcludeOtherPlatformsAndBetas(bundleID: String, version: String) throws {
        let recipe = try #require(ChangelogRecipeRegistry.recipe(forBundleID: bundleID, channel: .stable))
        let pattern = try #require(recipe.tagPattern)
        #expect(VendorProbeRecipe.extractVersion(from: "v" + version, pattern: pattern) == version)
        for other in ["v" + version + "-beta.1", "windows-v" + version, "linux-v" + version] {
            #expect(VendorProbeRecipe.extractVersion(from: other, pattern: pattern) == nil)
        }
    }

    @Test func strokeMouseUsesArchitectureSpecificFeed() {
        let feed = SparkleFeedCatalog.feed(forBundleID: "com.strokemouse.app")
        #expect(feed?.lastPathComponent == "appcast-arm64.xml")
    }

    @Test(arguments: [
        ("0.0.1", true), ("0.0.39", true), ("0.0.40", false), ("0.0.99", false),
        ("0.0.100", false), ("0.1.0", false), ("1.0.0", false),
    ])
    func strokeMouseSigningBoundary(version: String, manual: Bool) {
        let app = InstalledApp(
            name: "StrokeMouse", bundleID: "com.strokemouse.app",
            shortVersion: version, buildVersion: nil,
            path: URL(fileURLWithPath: "/Applications/ZZFixture-StrokeMouse.app"),
            isMASApp: false, sparkleFeedURL: nil,
            sparkleEdPublicKey: "r7wkJJQQ3KKQsRGN0vpjpyEXfgHvDNmnHQZs1odzULc=", releaseChannel: .stable)
        let refusal = OneClickGateRegistry.withholding(app, offering: nil)
        #expect((refusal != nil) == manual)
    }
}
