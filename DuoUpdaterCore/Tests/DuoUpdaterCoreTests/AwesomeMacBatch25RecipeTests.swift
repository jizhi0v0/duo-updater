import Foundation
import Testing
@testable import DuoUpdaterCore

@Suite struct AwesomeMacBatch25RecipeTests {
    @Test func sideNotesUsesTheDetailedListInsteadOfTheSummary() throws {
        let recipe = try #require(ChangelogRecipeRegistry.recipes(forBundleID: "com.apptorium.SideNotes-paddle").first)
        let body = """
            <item><title>1.6.6</title><sparkle:minimumSystemVersion>13</sparkle:minimumSystemVersion>
            <description><![CDATA[<p>Fixed an issue.</p><h2>Bug Fixes</h2>
            <ul><li>Fixed a launch problem.</li></ul><a href="/">Read more</a>]]></description>
            <pubDate>2026-09-21T08:46:00+02:00</pubDate></item>
            """
        let entry = try #require(ChangelogService.parse(recipe, body: body)?.entries.first)
        #expect(entry.content.first == .heading("Bug Fixes"))
        #expect(entry.items == ["Fixed a launch problem."])
    }

    @Test func zipicAcceptsChineseAndEnglishReleasePages() throws {
        let recipe = try #require(ChangelogRecipeRegistry.recipes(forBundleID: "studio.5km.zipic").first)
        for lang in ["zh", "en"] {
            let page = URL(string: "https://releases.5km.tech/zipic/Zipic%201.10.11.\(lang).html")!
            #expect(recipe.acceptedFeedPage(page) == page)
        }
        let body = """
            <h1>🎉 Zipic v1.10.11 发布日志</h1>
            <h2>注意事项</h2><ul><li><strong>保留源文件</strong> 以便编辑。</li></ul></body>
            """
        let entry = try #require(ChangelogService.parse(recipe, body: body)?.entries.first)
        #expect(entry.version == "1.10.11")
        #expect(entry.content.first == .heading("注意事项"))
        #expect(entry.items.first?.contains("保留源文件") == true)
    }

    @Test func displayBuddyKeepsReleasesSeparate() throws {
        let recipe = try #require(ChangelogRecipeRegistry.recipes(forBundleID: "com.sids.DisplayBuddy").first)
        let body = """
            <h2>3.9.9: Controls</h2>
            <p><em>Released on November 11, 2026</em></p><h4>New Features</h4>
            <ul><li>Added shortcuts.</li></ul>
            <h2>3.9.6</h2><p><em>Released on August 29, 2026</em></p>
            <ul><li>Fixed brightness.</li></ul></div>
            """
        let log = try #require(ChangelogService.parse(recipe, body: body))
        #expect(log.entries.map(\.version) == ["3.9.9", "3.9.6"])
        let entry = try #require(log.entries.first)
        #expect(entry.items == ["Added shortcuts."])
    }

    @Test func devKnifeHistoryKeepsDatesAndReleasesTogether() throws {
        let recipe = try #require(ChangelogRecipeRegistry.recipes(forBundleID: "com.solotuna.devknife").first)
        let body = """
            <h2>1.20.0 (2026-11-24)</h2><ul><li>Added a tool.</li></ul>
            <h2>1.19.0 (2026-10-04)</h2><ul><li>Added key bindings.</li></ul></body>
            """
        let log = try #require(ChangelogService.parse(recipe, body: body))
        #expect(log.entries.map(\.version) == ["1.20.0", "1.19.0"])
        #expect(log.entries.first?.items == ["Added a tool."])
    }

    @Test func dropzoneRejectsAnotherMajorVersion() throws {
        let recipe = try #require(ChangelogRecipeRegistry.recipes(forBundleID: "com.aptonic.Dropzone4").first)
        let current = try #require(ChangelogRecipeRegistry.recipes(forBundleID: "com.aptonic.Dropzone5").first)
        let page = URL(string: "https://updates.aptonic.com/dz5/releasenotes/5.2.0.html")!
        #expect(current.acceptedFeedPage(page) == page)
        #expect(recipe.acceptedFeedPage(page) == nil)
        let body = "<h2>New in Dropzone 4.80.77</h2><div><ul><li>Minor fixes</li></ul></div></body>"
        let entry = try #require(ChangelogService.parse(recipe, body: body)?.entries.first)
        #expect(entry.items == ["Minor fixes"])
    }
}
