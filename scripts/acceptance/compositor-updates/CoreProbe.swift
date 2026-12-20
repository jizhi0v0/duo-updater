import Foundation

public enum CompositorCoreProbe {
    private struct ProbeFailure: Error, CustomStringConvertible {
        let description: String
    }

    private static func expect(_ condition: Bool, _ message: String) throws {
        if !condition {
            throw ProbeFailure(description: message)
        }
    }

    public static func run() throws {
        let bundleID = "com.wonderassembly.compositor"
        let expectedSource = "https://api.github.com/repos/robbietilton/compositor/releases?per_page=40"
        let expectedFeed = "https://raw.githubusercontent.com/robbietilton/Compositor/main/appcast.xml"

        // 1. compositor-changelog-recipe
        guard let recipe = ChangelogRecipeRegistry.recipe(forBundleID: bundleID, channel: .stable) else {
            throw ProbeFailure(description: "Missing stable ChangelogRecipe for \(bundleID)")
        }
        try expect(recipe.source.absoluteString == expectedSource,
                   "Unexpected changelog source: \(recipe.source.absoluteString)")
        let stablePayload = #"""
        [
          {"tag_name":"v2.0","prerelease":false,"draft":false,"published_at":"2026-12-19T22:16:20Z","body":"- Retro Print filter.\n- Bloom Threshold slider."},
          {"tag_name":"v1.9.5","prerelease":false,"draft":false,"published_at":"2026-12-17T05:33:21Z","body":"- Smoother Warp mesh curves."}
        ]
        """#
        guard let history = ChangelogService.parse(recipe, body: stablePayload) else {
            throw ProbeFailure(description: "ChangelogService.parse returned nil for stable releases")
        }
        try expect(history.entries.map(\.version) == ["2.0", "1.9.5"],
                   "Unexpected parsed versions: \(history.entries.map(\.version))")
        try expect(history.entries[0].items == ["Retro Print filter.", "Bloom Threshold slider."],
                   "Unexpected 2.0 items: \(history.entries[0].items)")
        try expect(history.entries[1].items == ["Smoother Warp mesh curves."],
                   "Unexpected 1.9.5 items: \(history.entries[1].items)")

        let feedURL = URL(string: expectedFeed)!
        let appcastXML = """
        <rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
          <channel><item>
            <sparkle:version>92</sparkle:version>
            <sparkle:shortVersionString>2.0</sparkle:shortVersionString>
            <changes><![CDATA[Retro Print filter.]]></changes>
            <enclosure url="https://github.com/robbietilton/Compositor/releases/download/v2.0/Compositor.dmg" type="application/octet-stream" />
          </item></channel>
        </rss>
        """
        let items = SparkleAppcastSource.parsedItems(Data(appcastXML.utf8), feedURL: feedURL, bundleID: bundleID)
        try expect(SparkleAppcastSource.structuredChangelog(from: items, bundleID: bundleID) == nil,
                   "Expected non-standard <changes> tag to produce no inline Sparkle changelog")
        let installed = InstalledApp(
            name: "Compositor", bundleID: bundleID, shortVersion: "1.9.5", buildVersion: "91",
            path: URL(fileURLWithPath: "/Applications/Compositor.app"),
            isMASApp: false, sparkleFeedURL: feedURL)
        let remote = RemoteVersion(shortVersion: "2.0", version: "92", downloadURL: items.first?.enclosureURL,
                                   sourceName: "Sparkle", structuredChangelog: nil)
        let update = UpdateResult(app: installed, remote: remote, status: .updateAvailable(latest: "2.0"))
        try expect(ChangelogRecipeSelection.recipe(for: update)?.bundleID == bundleID,
                   "Expected ChangelogRecipeSelection to select Compositor GitHub changelog recipe")
        print("CASE compositor-changelog-recipe")

        // 2. compositor-changelog-rejects-prerelease
        let mixedPayload = #"""
        [
          {"tag_name":"v2.1-rc.1","prerelease":false,"draft":false,"published_at":"2026-12-20T08:00:00Z","body":"- Unflagged RC"},
          {"tag_name":"release-2.1","prerelease":false,"draft":false,"published_at":"2026-12-20T07:00:00Z","body":"- Non-matching tag"},
          {"tag_name":"v2.0","prerelease":false,"draft":false,"published_at":"2026-12-19T22:16:20Z","body":"- Stable release"}
        ]
        """#
        guard let filtered = ChangelogService.parse(recipe, body: mixedPayload) else {
            throw ProbeFailure(description: "ChangelogService.parse returned nil for mixed payload")
        }
        try expect(filtered.entries.map(\.version) == ["2.0"],
                   "Expected prerelease and non-matching tags to be rejected, got \(filtered.entries.map(\.version))")
        print("CASE compositor-changelog-rejects-prerelease")
    }
}
