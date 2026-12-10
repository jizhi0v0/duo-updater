import Foundation
import Testing
@testable import DuoUpdaterCore

@Suite struct PikaChannelTests {
    @Test func supportedDirectCopiesFollowOnlyTheBooleanPreference() {
        let stable = com_superhighfives_Pika.stableFeed
        let beta = com_superhighfives_Pika.betaFeed

        let disabled = com_superhighfives_Pika.resolve(
            betaUpdates: false, declaredFeed: stable, installedVersion: "2.1.0-beta1")
        #expect(disabled?.channel == .stable)
        #expect(disabled?.feedOverride == stable)

        let enabled = com_superhighfives_Pika.resolve(
            betaUpdates: true, declaredFeed: stable, installedVersion: "2.1.1")
        #expect(enabled?.channel == .beta)
        #expect(enabled?.feedOverride == beta)
    }

    @Test func fillsTheLegacyFeedAndHonorsTheFirstBetaCapableBuild() {
        let initial = com_superhighfives_Pika.resolve(betaUpdates: true, installedVersion: "0.0.1")
        let beforeBeta = com_superhighfives_Pika.resolve(betaUpdates: true, installedVersion: "0.0.7")
        let firstBeta = com_superhighfives_Pika.resolve(betaUpdates: true, installedVersion: "0.0.8-beta1")
        #expect(initial?.feedOverride == com_superhighfives_Pika.stableFeed)
        #expect(beforeBeta?.feedOverride == com_superhighfives_Pika.stableFeed)
        #expect(firstBeta?.feedOverride == com_superhighfives_Pika.betaFeed)
    }

    @Test func bindingLeavesStoreCopiesAndOtherDeclaredFeedsAlone() {
        let store = com_superhighfives_Pika.resolve(betaUpdates: true, hasSparklePublicKey: false)
        #expect(store == nil)
        let storeViaDispatch = ChannelBinding.resolve(
            bundleID: com_superhighfives_Pika.bundleID,
            bundleStrings: ["CFBundleShortVersionString": "2.1.1"],
            bundleURL: URL(fileURLWithPath: "/Applications/Pika.app"))
        #expect(storeViaDispatch == nil)

        let otherFeed = com_superhighfives_Pika.resolve(
            betaUpdates: true, declaredFeed: URL(string: "https://example.com/feed.xml"))
        #expect(otherFeed == nil)
    }

    @Test func preferenceTimeoutDistinguishesBetaCapableLegacyAndStoreCopies() {
        let id = com_superhighfives_Pika.bundleID
        let bounded = BoundedBlockingWork(label: "pika-timeout")
        bounded.mark(id.lowercased(), stuck: true)
        func timedOut(_ version: String, hasKey: Bool) -> ResolvedChannel? {
            var strings = ["CFBundleShortVersionString": version]
            if hasKey { strings["SUPublicEDKey"] = "key" }
            return ChannelBinding.resolve(bundleID: id, bundleStrings: strings,
                                          bundleURL: URL(fileURLWithPath: "/Applications/Pika.app"),
                                          bounded: bounded)
        }
        #expect(timedOut("0.0.8-beta1", hasKey: true)?.channel == .undetermined)
        #expect(timedOut("0.0.7", hasKey: true)?.channel == .stable)
        #expect(timedOut("2.1.1", hasKey: false) == nil)
    }

    @Test func changelogFiltersPrereleasesOnStableAndRetainsTheirHeadingsOnBeta() throws {
        let feed = """
        <rss><channel>
          <item>
            <title>v2.1.1 - I (Still) Have More Than Enough</title>
            <description><![CDATA[
              <h3>Updates and bug fixes</h3>
              <ul><li><strong>Popover:</strong> the toolbar has a solid background.</li></ul>
            ]]></description>
            <pubDate>Sun, 29 Nov 2026 20:04:30 -0800</pubDate>
          </item>
          <item>
            <title>v2.1.0-beta1 - All Of Everything, Erased</title>
            <description><![CDATA[
              <h3>New features</h3>
              <ul><li><strong>Floating contrast bar:</strong> contrast sits over the colours.</li></ul>
            ]]></description>
            <pubDate>Sun, 22 Nov 2026 23:50:18 -0800</pubDate>
          </item>
        </channel></rss>
        """
        let stable = try #require(ChangelogRecipeRegistry.recipe(
            forBundleID: com_superhighfives_Pika.bundleID, channel: .stable))
        let beta = try #require(ChangelogRecipeRegistry.recipe(
            forBundleID: com_superhighfives_Pika.bundleID, channel: .beta))
        let stableNotes = try #require(ChangelogExtractor.extract(from: feed, using: stable))
        let betaNotes = try #require(ChangelogExtractor.extract(from: feed, using: beta))
        #expect(stableNotes.entries.map(\.version) == ["2.1.1"])
        #expect(betaNotes.entries.map(\.version) == ["2.1.1", "2.1.0-beta1"])
        #expect(stableNotes.entries.first?.content == [
            .heading("Updates and bug fixes"),
            .note("Popover: the toolbar has a solid background."),
        ])
        #expect(betaNotes.entries.last?.content.first == .heading("New features"))
    }
}
