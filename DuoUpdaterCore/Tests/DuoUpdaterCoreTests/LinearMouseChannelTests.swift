import Foundation
import Testing
@testable import DuoUpdaterCore

@Suite struct LinearMouseChannelTests {
    // Version and channel fields from the vendor feed on 2026-12-10.
    private static let feed = """
    <rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
      <channel>
        <item>
          <sparkle:version>0.14.0-beta.1</sparkle:version>
          <sparkle:channel>beta</sparkle:channel>
          <enclosure url="https://dl.linearmouse.org/v0.14.0-beta.1/LinearMouse.dmg" type="application/octet-stream" />
        </item>
        <item>
          <sparkle:version>0.13.0</sparkle:version>
          <enclosure url="https://dl.linearmouse.org/v0.13.0/LinearMouse.dmg" type="application/octet-stream" />
        </item>
      </channel>
    </rss>
    """

    @Test func earlyBuildsDidNotFollowThePreference() {
        #expect(LinearMouseChannel.resolve(betaEnabled: true, installedVersion: "0.5.3-beta.1").channel == .stable)
        #expect(LinearMouseChannel.resolve(betaEnabled: true, installedVersion: "0.5.3-beta.2").channel == .beta)
        #expect(LinearMouseChannel.resolve(betaEnabled: true, installedVersion: "0.5.3").channel == .beta)
    }

    @Test func unreadPreferenceOnlyHoldsUpdatesForVersionsThatUseIt() {
        #expect(LinearMouseChannel.resolve(installedVersion: "0.5.3-beta.1") { nil }.channel == .stable)
        #expect(LinearMouseChannel.resolve(installedVersion: "0.13.0-beta.7") { nil }.channel == .undetermined)
    }

    @Test func stalledPreferenceReadHoldsTheInstalledAppOnTheNextCheck() {
        let bounded = BoundedBlockingWork(label: "test")
        bounded.mark(LinearMouseChannel.bundleID.lowercased(), stuck: true)
        let resolution = ChannelBinding.resolve(
            bundleID: LinearMouseChannel.bundleID,
            bundleStrings: ["CFBundleShortVersionString": "0.13.0-beta.7"],
            bundleURL: URL(fileURLWithPath: "/Applications/LinearMouse.app"), bounded: bounded)
        #expect(resolution?.channel == .undetermined)
    }

    @Test(arguments: [false, true])
    func toggleSelectsTheFeedTrack(betaEnabled: Bool) {
        let resolution = LinearMouseChannel.resolve(betaEnabled: betaEnabled, installedVersion: "0.13.0-beta.7")
        // A beta build with its toggle off must follow untagged items, even
        // though the version itself would otherwise infer beta.
        let app = InstalledApp(
            name: "LinearMouse", bundleID: LinearMouseChannel.bundleID,
            shortVersion: "0.13.0-beta.7", buildVersion: "0.13.0-beta.7",
            path: URL(fileURLWithPath: "/Applications/LinearMouse.app"),
            isMASApp: false, sparkleFeedURL: URL(string: "https://linearmouse.app/appcast.xml"),
            releaseChannel: resolution.channel, channelIsAuthoritative: true)
        let offer = SparkleAppcastSource.bestItem(
            for: app, from: SparkleAppcastParser.parse(Data(Self.feed.utf8)),
            osVersion: "27.2", hostArch: .arm64, allowingIntelTranslation: false)
        #expect(offer?.version == (betaEnabled ? "0.14.0-beta.1" : "0.13.0"))
    }
}
