import Foundation
import Testing
@testable import DuoUpdaterCore

@Suite struct TransmissionChangelogTests {
    @Test func onlyTheObservedHTTPFeedIsReplaced() {
        let bundleID = "org.m0k.transmission"
        let declared = URL(string: "http://update.transmissionbt.com/appcast.xml")!
        let live = URL(string: "https://update.transmissionbt.com/appcast.xml")!
        #expect(SparkleFeedCatalog.replacement(forBundleID: bundleID, declaredFeed: declared) == live)
        #expect(SparkleFeedCatalog.replacement(forBundleID: bundleID, declaredFeed: live) == nil)
        #expect(SparkleFeedCatalog.replacement(forBundleID: "com.example.other", declaredFeed: declared) == nil)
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
