import Foundation
import Testing
@testable import DuoUpdaterCore

@Suite struct AwesomeMacBatch24RecipeTests {
    @Test func subEthaEditUsesTheDirectFeedAndReleasePage() throws {
        let id = "de.codingmonkeys.SubEthaEdit.MacFULL"
        let recipe = try #require(ChangelogRecipeRegistry.recipes(forBundleID: id).first)
        #expect(SparkleFeedCatalog.feed(forBundleID: id) == URL(string: "https://subethaedit.net/appcast.xml"))
        let page = URL(string: "https://subethaedit.net/Releases/ReleaseNotes-5.2.4.html")!
        #expect(recipe.acceptedFeedPage(page) == page)
        let body = """
            <title>SubEthaEdit 5.2.4 Update</title>
            <body><h4>Maintenance</h4><ul><li>Improved localization.</li></ul></body>
            """
        let entry = try #require(ChangelogService.parse(recipe, body: body)?.entries.first)
        #expect(entry.content.first == .heading("Maintenance"))
        #expect(entry.items == ["Improved localization."])
    }

    @Test func processSpyKeepsEachArticleSeparate() throws {
        let recipe = try #require(ChangelogRecipeRegistry.recipes(forBundleID: "com.itone.ProcessSpy").first)
        let body = """
            <article class="shadow"><h2 class="text-xl">
              Version 1.15.2
            </h2><ul><li>Added a language.</li></ul></article>
            <article><h2>Version 1.15.1</h2><ul><li>Added a helper.</li></ul></article>
            """
        let entries = try #require(ChangelogService.parse(recipe, body: body)?.entries)
        #expect(entries.map(\.version) == ["1.15.2", "1.15.1"])
        #expect(entries.first?.items == ["Added a language."])
    }

    @Test func tungstenEdgeUsesLocalizedPages() throws {
        let recipe = try #require(ChangelogRecipeRegistry.recipes(forBundleID: "com.caye.macosdockcc.v2").first)
        let page = URL(string: "https://tungstenedge.app/release-notes/Tungsten-Edge-0.19.1.zh-Hans.html")!
        #expect(recipe.acceptedFeedPage(page) == page)
        let body = "<h1>0.19.1 更新说明</h1><ul><li>修复窗口显示问题。</li></ul></body>"
        let entry = try #require(ChangelogService.parse(recipe, body: body)?.entries.first)
        #expect(entry.version == "0.19.1")
        #expect(entry.items == ["修复窗口显示问题。"])
    }

    @Test func slothKeepsHeadingOutOfItemCount() throws {
        let recipe = try #require(ChangelogRecipeRegistry.recipes(forBundleID: "org.sveinbjorn.Sloth").first)
        let body = """
            <item><title>Version 3.6</title><pubDate>Wednesday, 22 Apr 2026 15:33:00 +0000</pubDate>
            <description><![CDATA[<h2>New in Sloth 3.6</h2>
            <ul><li>Performance improvements</li></ul>]]></description></item>
            """
        let entry = try #require(ChangelogService.parse(recipe, body: body)?.entries.first)
        #expect(entry.content.first == .heading("New in Sloth 3.6"))
        #expect(entry.items.count == 1)
    }
}
