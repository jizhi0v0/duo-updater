import Foundation
import Testing
@testable import DuoUpdaterCore

@Suite struct TransmitRecipeTests {
    private let original = URL(string: "https://www.panic.com/updates/update.php")!

    @Test func replacesOnlyTheBareFeedOfTransmit5StableCopies() {
        for version in ["5.0", "5.6.0", "5.11.6"] {
            #expect(SparkleFeedCatalog.replacement(
                forBundleID: "com.panic.Transmit", declaredFeed: original,
                installedVersion: version) == com_panic_Transmit.stableFeed)
        }
        for version in [nil, "4.4.13", "5.0b1", "6.0b4", "6.0", "50.1"] {
            #expect(SparkleFeedCatalog.replacement(
                forBundleID: "com.panic.Transmit", declaredFeed: original,
                installedVersion: version) == nil)
        }
        #expect(SparkleFeedCatalog.replacement(
            forBundleID: "com.panic.Transmit", declaredFeed: com_panic_Transmit.stableFeed,
            installedVersion: "5.11.6") == nil)
        #expect(SparkleFeedCatalog.replacement(
            forBundleID: "com.panic.Nova", declaredFeed: original,
            installedVersion: "5.11.6") == nil)
    }

    @Test func acceptsOnlyTransmit5StableItemsAndParsesPanicArchiveURL() throws {
        let response = """
            <rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
            <channel>
            <item><title>Version 5.11.7</title>
            <sparkle:minimumSystemVersion>13.0</sparkle:minimumSystemVersion>
            <sparkle:releaseNotesLink>https://help.panic.com//releasenotes/transmit5/</sparkle:releaseNotesLink>
            <enclosure sparkle:shortVersionString="5.11.7" sparkle:version="821687"
            url="https://download.panic.com/transmit/Transmit 5.11.7.zip"
            length="37636162" type="application/octet-stream" sparkle:validateBundleCodeSignature="yes"/>
            </item>
            <item><enclosure sparkle:shortVersionString="6.0" sparkle:version="900000"
            url="https://download.panic.com/transmit/Transmit 6.0.zip"/></item>
            <item><enclosure sparkle:shortVersionString="5.12.0b1" sparkle:version="900001"
            url="https://download.panic.com/transmit/Transmit 5.12.0b1.zip"/></item>
            </channel></rss>
            """
        let items = SparkleAppcastSource.parsedItems(
            Data(response.utf8), feedURL: com_panic_Transmit.stableFeed,
            bundleID: com_panic_Transmit.bundleID)
        #expect(items.map(\.shortVersionString) == ["5.11.7"])
        let item = try #require(items.first)
        #expect(item.version == "821687")
        #expect(item.enclosureURL?.absoluteString == "https://download.panic.com/transmit/Transmit%205.11.7.zip")
        #expect(item.minimumSystemVersion == "13.0")
    }

    @Test func protectsTheCopiesThatCanStillHaveTransmitDisk() throws {
        let gate = try #require(com_panic_Transmit.set.oneClickGates.first)
        for (version, admitted) in [("4.4.13", false), ("5.0", false), ("5.5.3", false),
                                    ("5.6.0", true), ("5.11.6", true), ("6.0b1", false)] {
            let app = InstalledApp(
                name: "Transmit", bundleID: com_panic_Transmit.bundleID, shortVersion: version,
                buildVersion: nil, path: URL(fileURLWithPath: "/Transmit.app"),
                isMASApp: false, sparkleFeedURL: original)
            #expect(gate.admits(app) == admitted)
        }
    }

    @Test func preservesReleaseDateVendorHeadingsAndFirstItem() throws {
        let recipe = try #require(com_panic_Transmit.set.changelogs.first)
        let body = """
            <article class="postBody">
            <h2 id="5117">5.11.7</h2>
            <ul><li>October 1st, 2026</li></ul>
            <h3 id="fixed">Fixed</h3>
            <ul><li>Fixed drag and drop of file browser items when using column view</li></ul>
            </article>
            <article class="postBody">
            <h2 id="5114">5.11.4</h2>
            <ul><li>February 5, 2026</li></ul>
            <h3 id="added">Added</h3>
            <ul><li>Mac App Store: Added support for Bitwarden&rsquo;s SSH agent</li></ul>
            <h3 id="fixed">Fixed</h3>
            <ul><li>SFTP: Fixed a problem that prevented using escaped spaces in <code>IdentityAgent</code> path</li></ul>
            </article>
            """
        let notes = try #require(ChangelogExtractor.extract(from: body, using: recipe))
        #expect(notes.entries.map(\.version) == ["5.11.7", "5.11.4"])
        #expect(notes.entries.first?.date == "October 1st, 2026")
        #expect(notes.entries.first?.items.count == 1)
        #expect(notes.entries.first?.content.first == .heading("Fixed"))
        #expect(notes.entries.last?.content.contains(.heading("Added")) == true)
        #expect(notes.entries.last?.items.contains(where: { $0.contains("Mac App Store:") }) == true)
        #expect(recipe.acceptedFeedPage(URL(string: "https://help.panic.com//releasenotes/transmit5/")) != nil)
        #expect(recipe.acceptedFeedPage(URL(string: "https://help.panic.com/releasenotes/transmit6/")) == nil)
    }
}
