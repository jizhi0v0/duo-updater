import Testing
@testable import DuoUpdaterCore

@Test func scappleChangelogKeepsProseAndNestedFixes() throws {
    let recipe = try #require(ChangelogRecipeRegistry.recipes(forBundleID: "com.literatureandlatte.scapple").first)
    // Three accordion shapes from the official macOS history, with shortened notes.
    let html = """
        <h3 class="accordion-title with-date"> Scapple 1.5.4<div class="accordion-date">13 November, 2025</div></h3>
        <div class="accordion-content"><div class="accordion-content-padding">
        <p><a class="download-icon-text" href="https://example.com/Scapple.zip">Download</a></p>
        <p>Users on older systems can skip this update.</p>
        <h4 id="v154-bug-fixes">Bug Fixes</h4><ul><li>Fixed a macOS 26.1 issue.</li></ul>
        </div></div>
        <h3 class="accordion-title with-date"> Scapple 1.5.0<div class="accordion-date">7th February 2025</div></h3>
        <div class="accordion-content"><div class="accordion-content-padding">
        <ul><li>Restored the native title bar:<ul><li>Fixed full-screen drawing.</li>
        <li>Restored window tabs.</li></ul></li></ul>
        </div></div>
        <h3 class="accordion-title with-date"> Scapple 1.0.0<div class="accordion-date">23rd April 2013</div></h3>
        <div class="accordion-content"><div class="accordion-content-padding">
        <p>Initial Release.</p>
        </div></div>
        """
    let log = try #require(ChangelogService.parse(recipe, body: html))
    #expect(log.entries.map(\.version) == ["1.5.4", "1.5.0", "1.0.0"])
    #expect(log.entries.map(\.items) == [
        ["Users on older systems can skip this update.", "Fixed a macOS 26.1 issue."],
        ["Restored the native title bar:", "Fixed full-screen drawing.", "Restored window tabs."],
        ["Initial Release."],
    ])
}
