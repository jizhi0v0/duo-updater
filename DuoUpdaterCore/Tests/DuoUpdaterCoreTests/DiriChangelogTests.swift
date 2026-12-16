import Foundation
import Testing
@testable import DuoUpdaterCore

@Test func diriChangelogMatchesBothMacGenerations() throws {
    let recipe = try #require(ChangelogRecipeRegistry.recipe(forBundleID: "com.dirijor.diri"))
    let releases = #"""
    [
      {"tag_name":"updates","prerelease":false,"draft":false,"body":"- Holds appcast-v2.json"},
      {"tag_name":"odin-v2.0.0-beta.9","prerelease":true,"draft":false,"body":"- Beta only"},
      {"tag_name":"odin-v2.0.1","prerelease":false,"draft":false,"body":"- Type `/` in the message box to pick one of the agent's skills or commands."},
      {"tag_name":"v0.11.6","prerelease":false,"draft":false,"body":"- Legacy fix"}
    ]
    """#
    let log = try #require(StructuredChangelogDecoder.decode(
        releases, format: .gitHubReleases, channel: recipe.channel,
        maxEntries: recipe.maxEntries, tagPattern: recipe.tagPattern))
    #expect(log.entries.map(\.version) == ["2.0.1", "0.11.6"])
}

@Test func diriOffersOnlyStableOdinMacZips() throws {
    let rules = GitHubReleaseRegistry.rules.filter { $0.bundleID == "com.dirijor.diri" }
    let legacy = try #require(rules.first { $0.installedExecutableMarker == nil })
    let prefix = try #require(legacy.tagRefPrefix)
    #expect("v0.12.0".hasPrefix(prefix))
    #expect(!"v2.0.8".hasPrefix(prefix))
    #expect(VendorProbeRecipe.extractVersion(from: "v0.12.0", pattern: legacy.versionPattern) == "0.12.0")
    #expect(VendorProbeRecipe.extractVersion(from: "odin-v2.0.1", pattern: legacy.versionPattern) == nil)
    let rule = try #require(rules.first { $0.installedExecutableMarker == "appcast-v2.json" })
    #expect(VendorProbeRecipe.extractVersion(from: "odin-v2.0.1", pattern: rule.versionPattern) == "2.0.1")
    for tag in ["v0.12.0", "odin-v2.0.0-beta.9", "odin-latest", "updates"] {
        #expect(VendorProbeRecipe.extractVersion(from: tag, pattern: rule.versionPattern) == nil)
    }
    let pattern = try #require(rule.installAssetPattern)
    let files = ["diri-2.0.1-windows-x86_64.zip", "diri-2.0.1-mac.dmg", "diri-2.0.1-mac.zip"]
    let assets = files.map { (name: $0, url: URL(fileURLWithPath: $0), size: nil as Int64?) }
    let picked = GitHubReleaseRule.installableAsset(from: assets, matching: pattern)
    #expect(picked?.url.lastPathComponent == "diri-2.0.1-mac.zip")
}
