import Foundation
import Testing
@testable import DuoUpdaterCore

@Suite struct DockDoorTests {
    private let bundleID = "com.ethanbills.DockDoor"

    @Test func optedInCopiesCanChooseTheTaggedUpdate() {
        // Installer items from DockDoor's appcast at c58cf6c. Stable is still
        // available to Beta users, but only they can select the newer beta.
        let appcast = """
        <rss xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle"><channel>
            <item>
                <sparkle:version>1.42.3b1</sparkle:version>
                <sparkle:shortVersionString>1.42.3b1</sparkle:shortVersionString>
                <sparkle:channel>beta</sparkle:channel>
                <sparkle:minimumSystemVersion>13.0</sparkle:minimumSystemVersion>
                <enclosure url="https://github.com/ejbills/DockDoor/releases/download/1.42.3b1/DockDoor.dmg" />
            </item>
            <item>
                <sparkle:version>1.42.2</sparkle:version>
                <sparkle:shortVersionString>1.42.2</sparkle:shortVersionString>
                <sparkle:minimumSystemVersion>13.0</sparkle:minimumSystemVersion>
                <enclosure url="https://github.com/ejbills/DockDoor/releases/download/1.42.2/DockDoor.dmg" />
            </item>
        </channel></rss>
        """
        let items = SparkleAppcastParser.parse(Data(appcast.utf8))

        func versions(for preference: String?, installedVersion: String = "1.42.1") -> [String] {
            let resolved = com_ethanbills_DockDoor.resolve(installedVersion: installedVersion) { preference }
            let app = InstalledApp(
                name: "DockDoor", bundleID: bundleID, shortVersion: installedVersion, buildVersion: installedVersion,
                path: URL(fileURLWithPath: "/Applications/DockDoor.app"), isMASApp: false,
                sparkleFeedURL: URL(string: "https://dockdoor.kepler.cafe/appcast.xml"),
                sparkleChannelNames: resolved.sparkleChannelNames,
                releaseChannel: resolved.channel, channelIsAuthoritative: true)
            return SparkleAppcastSource.usableItems(for: app, from: items, osVersion: "15.7",
                                                    hostArch: .arm64).map(\.comparisonKey)
        }

        #expect(versions(for: nil) == ["1.42.2"])
        #expect(versions(for: "stable") == ["1.42.2"])
        #expect(versions(for: "Beta") == ["1.42.2"])
        #expect(versions(for: "beta") == ["1.42.3b1", "1.42.2"])
        #expect(versions(for: "beta", installedVersion: "1.18.4") == ["1.42.2"])
        #expect(versions(for: "beta", installedVersion: "1.18.4.6-pre1_19") == ["1.42.3b1", "1.42.2"])
        #expect(versions(for: "beta", installedVersion: "1.18.5") == ["1.42.3b1", "1.42.2"])
    }

    @Test func notesKeepTheObservedReleaseHeadingsAndTracks() throws {
        // Trimmed public GitHub release bodies for 1.42.5 and 1.42.3b1.
        let releases = #"""
        [
          {"tag_name":"1.42.5","prerelease":false,"draft":false,"published_at":"2026-11-18T00:48:00Z",
           "body":"## 🔧 Improvements & Stability\n- Updated translations in supported languages\n\n## 🐛 Bug Fixes\n- Minimized or hidden native tabs now show as one preview"},
          {"tag_name":"1.42.3b1","prerelease":true,"draft":false,"published_at":"2026-11-03T17:56:00Z",
           "body":"## 🔧 Improvements & Stability\n- Clearer Alternate Shortcuts description in Settings"}
        ]
        """#
        func entries(for channel: ReleaseChannel) throws -> [Changelog.Entry] {
            let recipe = try #require(ChangelogRecipeRegistry.recipe(forBundleID: bundleID, channel: channel))
            let format = try #require(recipe.structuredFormat)
            let decoded = try #require(StructuredChangelogDecoder.decode(
                releases, format: format, channel: recipe.channel,
                maxEntries: recipe.maxEntries, includesPromotedStable: recipe.includesPromotedStable,
                tagPattern: recipe.tagPattern))
            return decoded.entries
        }

        let stable = try entries(for: .stable)
        #expect(stable.map(\.version) == ["1.42.5"])
        let headings = try #require(stable.first).content.compactMap { block -> String? in
            if case .heading(let text) = block { return text }
            return nil
        }
        #expect(headings == ["🔧 Improvements & Stability", "🐛 Bug Fixes"])
        #expect(try entries(for: .beta).map(\.version) == ["1.42.5", "1.42.3b1"])
    }
}
