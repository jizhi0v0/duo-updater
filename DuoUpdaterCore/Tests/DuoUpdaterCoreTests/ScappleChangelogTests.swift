import Testing
@testable import DuoUpdaterCore

@Test func scappleChangelogKeepsUpgradeGuidanceBeforeTheFixes() throws {
    let recipe = try #require(ChangelogRecipeRegistry.recipes(forBundleID: "com.literatureandlatte.scapple").first)
    // The 1.5.4 appcast page places the compatibility guidance before its bug fixes.
    let html = """
        <header id="title-block-header">
        <h1 class="title">Scapple for macOS</h1>
        <p class="subtitle">Version 1.5.4</p>
        <p class="author">Literature &amp; Latte</p>
        <p class="date">13 November, 2025</p>
        </header>
        <p>Users on older systems can skip this update.</p>
        <h2 id="bug-fixes">Bug Fixes</h2>
        <ul><li>Fixed a macOS 26.1 issue.</li></ul>
        </body>
        """
    let log = try #require(ChangelogService.parse(recipe, body: html))
    let entry = try #require(log.entries.first)
    #expect(entry.version == "1.5.4")
    #expect(entry.items == ["Users on older systems can skip this update.", "Fixed a macOS 26.1 issue."])
}
