import Testing

@testable import DuoUpdaterCore

@Suite struct LightroomChangelogRecipeTests {
    @Test func onlyDirectLightroomUsesDesktopFixes() throws {
        let recipe = try #require(ChangelogRecipeRegistry.recipe(forBundleID: "com.adobe.lightroomCC"))
        #expect(ChangelogRecipeRegistry.recipe(forBundleID: "com.adobe.mas.lightroomCC") == nil)
        #expect(ChangelogRecipeRegistry.recipe(forBundleID: "com.adobe.LightroomClassicCC7") == nil)

        let html = #"""
        <h3>November 2026 (version 10.0) releases</h3>
        <div class="cmp-text "><ul><li>The right panel in Lightroom on desktop slides sideways.</li></ul></div>
        <h3>October 2025 Release (version 9.0)</h3>
        <ul><li><a href="/bug-report">Desktop fix</a></li></ul>
        <h2><a id="mobile"></a>Lightroom for mobile (iOS and Android)</h2>
        <h3>February 2026 release (version 11.2)</h3><ul><li>Mobile fix</li></ul>
        <h3>October 2024 release (version 10.0)</h3><ul><li>Mobile version with the same number</li></ul>
        <h2>Other resources</h2>
        """#
        let entries = try #require(ChangelogExtractor.extract(from: html, using: recipe)).entries
        #expect(entries.map(\.version) == ["10.0", "9.0"])
        #expect(entries.map(\.date) == ["November 2026", "October 2025"])
        #expect(entries.map(\.items) == [["The right panel in Lightroom on desktop slides sideways."], ["Desktop fix"]])
    }
}
