import Foundation
import Testing
@testable import DuoUpdaterCore

@Suite struct TransmissionChangelogTests {
    @Test func onlyTheObservedHTTPFeedIsReplaced() {
        let declared = URL(string: "http://update.transmissionbt.com/appcast.xml")!
        let live = URL(string: "https://update.transmissionbt.com/appcast.xml")!
        #expect(org_m0k_transmission.resolve(declaredFeed: declared) { false }.feedOverride == live)
        #expect(org_m0k_transmission.resolve(declaredFeed: live) { true }.feedOverride == nil)
        #expect(org_m0k_transmission.resolve(declaredFeed: URL(string: "http://example.com/appcast.xml")) {
            false
        }.feedOverride == nil)
    }

    @Test func historicallyUntaggedBetasRequireOptIn() {
        // Enclosures from appcast.xml at website commit 8ae03f96.
        let feed = URL(string: "https://update.transmissionbt.com/appcast.xml")!
        let xml = """
        <rss xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle"><channel>
            <item><enclosure url="https://github.com/transmission/transmission/releases/download/4.1.0-beta.5/Transmission-4.1.0-beta.5.dmg" sparkle:version="14718.1.5" sparkle:shortVersionString="4.1.0-beta.5"/></item>
            <item><enclosure url="https://github.com/transmission/transmission/releases/download/4.0.6/Transmission-4.0.6.dmg" sparkle:version="14718.0.699" sparkle:shortVersionString="4.0.6"/></item>
            <item><enclosure url="https://github.com/transmission/transmission-releases/raw/master/Transmission-3.00.dmg" sparkle:version="14714.3.0" sparkle:shortVersionString="3.00"/></item>
        </channel></rss>
        """
        let items = SparkleAppcastSource.parsedItems(Data(xml.utf8), feedURL: feed,
                                                       bundleID: org_m0k_transmission.bundleID)
        #expect(items.map(\.channel) == ["beta", nil, nil])
        var unlabelledBeta = items[0]
        unlabelledBeta.shortVersionString = nil
        #expect(org_m0k_transmission.isBeta(unlabelledBeta))

        func selectableVersions(installedVersion: String, optIn: Bool, signingID: String = "org.m0k.transmission") -> [String] {
            let channel = org_m0k_transmission.resolve(
                installedVersion: installedVersion, signingIdentifier: signingID) { optIn }.channel
            let app = InstalledApp(
                name: "Transmission", bundleID: org_m0k_transmission.bundleID,
                shortVersion: installedVersion, buildVersion: nil,
                path: URL(fileURLWithPath: "/Applications/Transmission.app"), isMASApp: false,
                sparkleFeedURL: feed, releaseChannel: channel, channelIsAuthoritative: true)
            return SparkleAppcastSource.usableItems(
                for: app, from: items, osVersion: "15.7", hostArch: .arm64).map(\.comparisonKey)
        }

        #expect(selectableVersions(installedVersion: "4.0.6", optIn: false) == ["14718.0.699", "14714.3.0"])
        #expect(selectableVersions(installedVersion: "4.0.6", optIn: true) == [
            "14718.1.5", "14718.0.699", "14714.3.0",
        ])
        #expect(selectableVersions(installedVersion: "2.84", optIn: true).first == "14718.1.5")
        #expect(selectableVersions(installedVersion: "2.50b1", optIn: false).first == "14718.1.5")
        #expect(selectableVersions(installedVersion: "4.0.0-beta.3", optIn: false).first == "14718.1.5")
        for optIn in [false, true] {
            #expect(selectableVersions(installedVersion: "4.1.0-beta.5", optIn: optIn, signingID: "Transmission").isEmpty)
        }
        #expect(ChangelogRecipeRegistry.recipe(forBundleID: org_m0k_transmission.bundleID, channel: .nightly) == nil)
        #expect(selectableVersions(installedVersion: "3.00", optIn: true).first == "14718.0.699")
        #expect(selectableVersions(installedVersion: "4.0.5", optIn: true).first == "14718.0.699")
    }

    @Test func macOSReleaseHeadingsAndBetaHistoryArePreserved() throws {
        // Trimmed GitHub release bodies from Transmission 4.1.5 and 4.1.0-beta.5.
        let response = #"""
        [
          {"tag_name":"4.1.5","prerelease":false,"draft":false,"published_at":"2026-12-08T13:42:58Z",
           "body":"## What's New in 4.1.5\n### All Platforms\n- Fixed a disk write error.\n### macOS Client\n- Fixed brief hangs when pausing, resuming, verifying, or adding torrents."},
          {"tag_name":"4.1.0-beta.5","prerelease":true,"draft":false,"published_at":"2026-01-06T03:18:13Z",
           "body":"## What's New in 4.1.0-beta.5\n### macOS Client\n- Fixed crash when opening the messages log."}
        ]
        """#
        func entries(for channel: ReleaseChannel) throws -> [Changelog.Entry] {
            let recipe = try #require(
                ChangelogRecipeRegistry.recipe(forBundleID: "org.m0k.transmission", channel: channel))
            let format = try #require(recipe.structuredFormat)
            return try #require(StructuredChangelogDecoder.decode(
                response, format: format, channel: recipe.channel, maxEntries: recipe.maxEntries,
                includesPromotedStable: recipe.includesPromotedStable, tagPattern: recipe.tagPattern)).entries
        }

        let stable = try entries(for: .stable)
        #expect(stable.map(\.version) == ["4.1.5"])
        let headings = try #require(stable.first).content.compactMap { block -> String? in
            if case .heading(let title) = block { return title }
            return nil
        }
        #expect(headings == ["All Platforms", "macOS Client"])
        #expect(try entries(for: .beta).map(\.version) == ["4.1.5", "4.1.0-beta.5"])
    }
}
