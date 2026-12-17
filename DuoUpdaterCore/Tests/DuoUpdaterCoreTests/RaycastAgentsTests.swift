import Testing
@testable import DuoUpdaterCore

@Test func raycastAgentsRequiresTahoeAndReadsMarketingVersion() throws {
    let probe = try #require(VendorProbeRegistry.recipes.first { $0.bundleID == "com.raycast.agents" })
    #expect(probe.runs(onOS: "26.0", arch: .arm64))
    #expect(!probe.runs(onOS: "15.7", arch: .arm64))
    #expect(!probe.runs(onOS: "26.0", arch: .x86_64))
    #expect(VendorProbeRecipe.extractVersion(
        from: #"{"version":"0.12.0.0","builds":[{"id":123}]}"#, pattern: probe.versionPattern) == "0.12.0.0")
}

@Test func raycastAgentsNotesSkipEmptyReleasesBeforeCapping() throws {
    let body = #"""
    {"releases":[{"version":"0.13.0.0","changelog":null},
      {"version":"0.12.0.0","created_at":"2026-12-17T14:24:34.540Z",
       "changelog":"### New\n- **Review:** \"Fix\"\r\n- [Details](https://example.org)"},
      {"version":"0.11.0.0","changelog":"- Earlier"}]}
    """#
    let notes = try #require(StructuredChangelogDecoder.decode(
        body, format: .raycastAgents, channel: .stable, maxEntries: 1))
    #expect(notes.entries.count == 1)
    let entry = try #require(notes.entries.first)
    #expect(entry.version == "0.12.0.0")
    #expect(entry.date == "2026-12-17")
    #expect(entry.items == ["New", "Review: \"Fix\"", "Details"])
}
