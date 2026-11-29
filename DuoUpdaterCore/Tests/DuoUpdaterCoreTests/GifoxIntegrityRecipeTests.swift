import Foundation
import Testing
@testable import DuoUpdaterCore

@Suite struct GifoxIntegrityRecipeTests {
    @Test func gifoxAppcastKeepsOnlyMatchingStableBuildsInTheSecondMajor() throws {
        let bundleID = com_gifox_gifox2.bundleID
        let feed = try #require(SparkleFeedCatalog.feed(forBundleID: bundleID))
        let xml = #"""
            <rss xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle" version="2.0"><channel>
              <item><enclosure url="https://d1fqctmfkpkkcg.cloudfront.net/gifox/010601.03.dmg"
                sparkle:version="010601.03" sparkle:shortVersionString="1.6.1+3"/></item>
              <item><enclosure url="https://d1fqctmfkpkkcg.cloudfront.net/gifox/021000.00.dmg"
                sparkle:version="021000.00" sparkle:shortVersionString="2.10.0+0"/></item>
              <item><enclosure url="https://d1fqctmfkpkkcg.cloudfront.net/gifox/030000.00.dmg"
                sparkle:version="030000.00" sparkle:shortVersionString="3.0.0+0"/></item>
              <item><enclosure url="https://d1fqctmfkpkkcg.cloudfront.net/gifox/030000.00.dmg"
                sparkle:version="030000.00" sparkle:shortVersionString="2.99.0+0"/></item>
              <item><enclosure url="https://d1fqctmfkpkkcg.cloudfront.net/gifox/021000.00.dmg"
                sparkle:version="021000.00" sparkle:shortVersionString="2.99.0+0"/></item>
              <item><enclosure url="https://d1fqctmfkpkkcg.cloudfront.net/gifox/021000.03.dmg"
                sparkle:version="021000.03" sparkle:shortVersionString="2.10.0-beta.3"/></item>
              <item><sparkle:channel>beta</sparkle:channel>
                <enclosure url="https://d1fqctmfkpkkcg.cloudfront.net/gifox/021000.03.dmg"
                sparkle:version="021000.03" sparkle:shortVersionString="2.10.0+3"/></item>
            </channel></rss>
            """#
        let data = Data(xml.utf8)
        let items = SparkleAppcastSource.parsedItems(data, feedURL: feed, bundleID: bundleID)
        #expect(items.map(\.shortVersionString) == ["2.10.0+0"])
        #expect(items.first?.version == "021000.00")
        let alternate = try #require(URL(string: "https://api.gifox.app/appcast"))
        #expect(SparkleAppcastSource.parsedItems(
            data, feedURL: alternate, bundleID: bundleID).map(\.version) == ["021000.00"])
        #expect(SparkleAppcastSource.parsedItems(data, feedURL: feed, bundleID: "com.gifox.gifox").count == 7)
    }

    @Test func gifoxHistoryUsesTheNotesInTheSameSection() throws {
        let recipe = try #require(ChangelogRecipeRegistry.recipe(forBundleID: "com.gifox.gifox2"))
        let html = #"""
            <section id="year-2026-version-3.0" class="Releases__ReleaseSection-sc-example"><div><div><time dateTime="2026-11-28">November 28, 2026</time>
              <h2 id="version-3.0.0">Gifox 3.0.0</h2></div></div>
              <div class="Releases__ReleaseNotes-sc-example"><ul><li>Gifox 3 change</li></ul></div>
            </section>
            <section class="Releases__ReleaseSection-sc-example"><div><div><time dateTime="2026-11-20">November 20, 2026</time>
              <h2 id="version-2.11.0">Gifox 2.11.0</h2></div></div></section>
            <section class="Releases__ReleaseSection-sc-example"><div><div><time dateTime="2026-06-30">June 30, 2026</time>
              <h2 id="version-2.10.0">Gifox 2.10.0</h2></div><ul><li>Download controls</li></ul></div>
              <div class="Releases__ReleaseNotes-sc-example">
                <h2><span><img src="icon"/></span>Improvements</h2><ul><li>New quick controls</li></ul>
                <h2>Fixes</h2><ul><li>Fixed a mouse cursor capture bug</li></ul>
              </div>
            </section>
            <section id="year-2018-version-1.6" class="Releases__ReleaseSection-sc-example"><div><div><time dateTime="2018-01-01">January 1, 2018</time>
              <h2 id="version-1.6.1">Gifox 1.6.1</h2></div></div>
              <div class="Releases__ReleaseNotes-sc-example"><ul><li>Gifox 1 change</li></ul></div>
            </section>
            """#
        let entries = try #require(ChangelogExtractor.extract(from: html, using: recipe)).entries
        #expect(entries.map(\.version) == ["2.10.0"])
        #expect(entries.first?.date == "2026-06-30")
        #expect(entries.first?.items == ["New quick controls", "Fixed a mouse cursor capture bug"])
        #expect(entries.first?.content.contains(.heading("Improvements")) == true)
    }

    @Test func integrityProbePinsTheRollingInstallerToTheFreeRelease() async throws {
        let recipe = try #require(com_peacockmedia_integrity.set.probes.first)
        let page = #"""
            <script type="application/ld+json">
            {
              "@context": "https://schema.org",
              "@type": "SoftwareApplication",
              "name": "Integrity",
              "downloadUrl": "https://peacockmedia.software/mac/integrity/integrity.dmg",
              "screenshot":"https://peacockmedia.software/mac/integrity-shot-1204-1.png",
              "softwareVersion":"12.13.1",
              "offers": {"@type": "Offer", "price": 0}
            }
            </script>
            """#
        let server = try RecipeVerificationTests.StubServer(body: page, contentType: "text/html")
        defer { server.stop() }
        let result = await VendorProbeSource().probeDiagnostic(recipe.with(url: server.url))
        let remote = try #require(result.remote)
        #expect(remote.shortVersion == "12.13.1")
        #expect(remote.downloadURL?.absoluteString == "https://peacockmedia.software/mac/integrity/integrity.dmg")
        #expect(remote.requiresExactPackageVersion)
        #expect(VendorProbeRecipe.extractVersion(
            from: page.replacingOccurrences(of: #""name": "Integrity""#, with: #""name": "Integrity Pro""#),
            pattern: recipe.versionPattern) == nil)
        #expect(VendorProbeRecipe.extractVersion(
            from: page.replacingOccurrences(of: "integrity.dmg", with: "integrity12103.dmg"),
            pattern: recipe.versionPattern) == nil)
    }

    @Test func integrityHistorySkipsAnEditionOnlyHeading() throws {
        let recipe = try #require(ChangelogRecipeRegistry.recipe(forBundleID: "com.peacockmedia.integrity"))
        let html = """
            <h3>12.13.1 Oct 2026</h3><ul><li>Improves help dialog</li></ul>
            <h3>12.10.3 (Integrity Pro) April 2025</h3><ul><li>Pro spellchecker</li></ul>
            <h3>v12.10.2 January 2025</h3><ul><li>Fixes a rare bug</li></ul>
            """
        let entries = try #require(ChangelogExtractor.extract(from: html, using: recipe)).entries
        #expect(entries.map(\.version) == ["12.13.1", "12.10.2"])
        #expect(entries.map(\.items) == [["Improves help dialog"], ["Fixes a rare bug"]])
    }
}
