import Testing
@testable import DuoUpdaterCore

@Test func karabinerReleaseNotesReadTheNumberedReleases() throws {
    let recipe = try #require(ChangelogRecipeRegistry.recipe(
        forBundleID: "org.pqrs.Karabiner-Elements.Settings", channel: .stable))
    let format = try #require(recipe.structuredFormat)
    let response = #"""
        [
          {"tag_name":"beta","prerelease":true,"draft":false,"body":"- Preview notes"},
          {"tag_name":"v17.0.0","prerelease":false,"draft":false,"published_at":"2026-11-26T23:02:09Z",
           "body":"- 🔔 Important Notes\n    - After upgrading, enable `Karabiner-Elements Privileged Daemons v3` under Background App Activity in System Settings."}
        ]
        """#
    let log = try #require(StructuredChangelogDecoder.decode(
        response, format: format, channel: recipe.channel, maxEntries: recipe.maxEntries))
    #expect(log.entries.map(\.version) == ["17.0.0"])
    #expect(log.entries.first?.items.contains(where: { $0.contains("Privileged Daemons v3") }) == true)
}
