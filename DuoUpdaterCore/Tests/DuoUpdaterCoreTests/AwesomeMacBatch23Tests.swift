import Foundation
import Testing

@testable import DuoUpdaterCore

struct AwesomeMacBatch23Tests {
    @Test(arguments: [
        ("dev.aerolite.Applite", "v1.4.2"),
        ("ilyomix.Cadran", "v2.0.3"),
        ("com.awesomemacapps.capso", "v1.2.12"),
        ("dev.aerolite.Applite", "v1.2"),
        ("ilyomix.Cadran", "v2.0"),
        ("com.zenangst.Keyboard-Cowboy", "3.28.4"),
        ("com.peetzweg.opensidecar.mac", "v1.33.0"),
        ("com.portkiller.app", "v3.4.0"),
    ])
    func stableHistoryExcludesUnflaggedCandidates(bundleID: String, tag: String) throws {
        let recipe = try #require(ChangelogRecipeRegistry.recipe(forBundleID: bundleID, channel: .stable))
        let body = #"""
        [
          {"tag_name":"\#(tag)-rc.1","prerelease":false,"draft":false,"published_at":"2026-11-30T08:00:00Z","body":"- Preview build"},
          {"tag_name":"\#(tag)","prerelease":false,"draft":false,"published_at":"2026-12-01T08:00:00Z","body":"## Fixes\n- Fixed a crash at startup"}
        ]
        """#
        let history = try #require(ChangelogService.parse(recipe, body: body))
        #expect(history.entries.map(\.version) == [String(tag.drop(while: { $0 == "v" }))])
    }

    @Test func siliconScopeKeepsProseOnlyRelease() throws {
        let recipe = try #require(ChangelogRecipeRegistry.recipe(forBundleID: "ai.calidalab.SiliconScope", channel: .stable))
        let xml = """
        <item><title>4.9.5</title><pubDate>Fri, 11 Dec 2026 00:25:12 +0700</pubDate>
        <sparkle:shortVersionString>4.9.5</sparkle:shortVersionString>
        <description><![CDATA[
        <p><b>Agent fix.</b> Releases unused pipes.</p>
        <p>Memory &amp; Bandwidth</p>
        ]]></description></item>
        """
        let entry = try #require(ChangelogService.parse(recipe, body: xml)?.entries.first)
        #expect(entry.version == "4.9.5")
        #expect(entry.items == ["Agent fix. Releases unused pipes.", "Memory & Bandwidth"])
    }

    @Test func ftopUsesTheUpdaterArchiveWithOrWithoutTheNewerDMG() throws {
        let rule = try #require(GitHubReleaseRegistry.rules.first { $0.bundleID == "dev.ftop.app" })
        let pattern = try #require(rule.installAssetPattern)
        let base = try #require(URL(string: "https://github.com/Nongfsq/ftop/releases/download/v0.2.11/"))
        let files = ["Ftop-0.2.11-arm64.dmg", "Ftop-0.2.11-arm64.zip"]
        let assets = files.map { (name: $0, url: base.appendingPathComponent($0), size: nil as Int64?) }
        for candidates in [assets, Array(assets.suffix(1))] {
            let selected = GitHubReleaseRule.installableAsset(from: candidates, matching: pattern, preferring: .arm64)
            #expect(selected?.url.lastPathComponent == files[1])
        }
    }
}
