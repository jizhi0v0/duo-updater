import Foundation
import Testing
@testable import DuoUpdaterCore

@Suite struct AwesomeMacBatch23RecipeTests {
    @Test func coreTunnelUsesTheLocalizedReleaseHeading() throws {
        let recipe = try #require(ChangelogRecipeRegistry.recipes(forBundleID: "io.coressh.tunnel-direct").first)
        let page = URL(string: "https://codinn.com/update/tunnel/Core%20Tunnel-5.2.2%20(5011).zh.html")!
        #expect(recipe.acceptedFeedPage(page) == page)
        let body = """
            <h1 class="title">版本 5 – 多项改进</h1>
            <h2 id="版本-522---2026-11-22">版本 5.2.2 - 2026-11-22</h2>
            <p>修正了授权检查。</p><ol><li>改进日期显示。</li></ol></body>
            """
        let entry = try #require(ChangelogService.parse(recipe, body: body)?.entries.first)
        #expect(entry.version == "5.2.2")
        #expect(entry.items == ["修正了授权检查。", "改进日期显示。"])
    }

    @Test func itsycalFollowsBothOSSpecificPages() throws {
        let recipe = try #require(ChangelogRecipeRegistry.recipes(forBundleID: "com.mowglii.ItsycalApp").first)
        let retired = URL(string: "https://s3.amazonaws.com/itsycal/itsycal-apple-silicon.xml")!
        #expect(SparkleFeedCatalog.replacement(
            forBundleID: recipe.bundleID, declaredFeed: retired) == recipe.source)
        for suffix in ["", "-macos11"] {
            let page = URL(string: "https://itsycal.s3.amazonaws.com/releasenotes\(suffix).html")!
            #expect(recipe.acceptedFeedPage(page) == page)
        }
        let body = """
            <!-- 2026-09-24 --><h4 id="0.15.15">Itsycal 0.15.15</h4>
            <ul><li>Improved calendar layout.</li></ul>
            <!-- 2026-08-30 --><h4>Itsycal 0.15.14</h4>
            <ul><li>Fixed an issue.</li></ul>
            """
        let entries = try #require(ChangelogService.parse(recipe, body: body)?.entries)
        #expect(entries.map(\.version) == ["0.15.15", "0.15.14"])
        #expect(entries.first?.items == ["Improved calendar layout."])
    }

    @Test func rewriteBarRetainsTheTitleAsAHeading() throws {
        let recipe = try #require(ChangelogRecipeRegistry.recipes(forBundleID: "com.m91michel.rewritebar").first)
        let body = """
            <item><title>2.39.0</title>
            <description><![CDATA[<h3>Model updates</h3>
            <ul><li>New provider support.</li></ul>]]></description>
            <pubDate>Tue, 17 Nov 2026 21:56:53 +0100</pubDate></item>
            """
        let entry = try #require(ChangelogService.parse(recipe, body: body)?.entries.first)
        #expect(entry.content.first == .heading("Model updates"))
        #expect(entry.items == ["New provider support."])
    }
}
