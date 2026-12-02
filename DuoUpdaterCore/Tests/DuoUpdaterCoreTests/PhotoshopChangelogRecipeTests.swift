import Testing
@testable import DuoUpdaterCore

@Suite struct PhotoshopChangelogRecipeTests {
    @Test func pairsArchivedLabelsWithTheirOwnBodies() throws {
        let recipe = try #require(ChangelogRecipeRegistry.recipe(forBundleID: "com.adobe.Photoshop"))
        let page = #"""
        <div class="cmp-text "><h2>November 2026 (version 28.0)</h2>
        <h3>Feature updates</h3><ul><li>New lighting controls</li><li>The current LTS is 27.11.1.</li></ul></div>
        <spectrum-accordion>
        <spectrum-accordion-item data-label="September 2026 (version 27.11)" data-titleid="item-sept"></spectrum-accordion-item>
        <spectrum-accordion-item data-label="August 2026 (version 27.10)" data-titleid="item-missing"></spectrum-accordion-item>
        <spectrum-accordion-item data-label="July 2026 (version 27.9.1)" data-titleid="item-july"></spectrum-accordion-item>
        </spectrum-accordion>
        <div class="item-july"><div class="cmp-text "><li>July fix</li></div></div>
        <div class="item-sept"><div class="aem-Grid grid"><div class="text aem-GridColumn"><div class="cmp-text ">
        <h3>Fixed issues</h3><li>September <span>fix</span></li></div></div></div></div>
        <footer><li>Unrelated link</li></footer>
        """#
        let entries = try #require(ChangelogExtractor.extract(from: page, using: recipe)?.entries)
        #expect(entries.map(\.version) == ["28.0", "27.11", "27.9.1"])
        #expect(entries.map(\.items) == [["New lighting controls", "The current LTS is 27.11.1."],
                                       ["September fix"], ["July fix"]])
        #expect(entries[1].date == "September 2026")
        #expect(ChangelogRecipeRegistry.recipe(forBundleID: "com.adobe.Photoshop", channel: .beta) == nil)
    }
}
