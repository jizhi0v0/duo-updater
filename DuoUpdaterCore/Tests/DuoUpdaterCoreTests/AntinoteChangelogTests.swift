import Foundation
import Testing
@testable import DuoUpdaterCore

struct AntinoteChangelogTests {
    private func recipe(_ version: String, offered: String? = nil) throws -> ChangelogRecipe {
        let app = InstalledApp(
            name: "Antinote", bundleID: "com.chabomakers.Antinote", shortVersion: version,
            buildVersion: version, path: URL(fileURLWithPath: "/Applications/Antinote.app"),
            isMASApp: false, sparkleFeedURL: URL(string: "https://antinote.io/updates/appcast.xml"))
        let remote = offered.map { RemoteVersion(shortVersion: $0, version: $0, downloadURL: nil, sourceName: "Sparkle") }
        let status = offered.map { UpdateStatus.updateAvailable(latest: $0) } ?? .unknown
        return try #require(ChangelogRecipeSelection.recipe(for: .init(app: app, remote: remote, status: status)))
    }

    @Test func installedBetaAndStableKeepDistinctNotesAfterTheSameFeedAnswer() throws {
        let remote = RemoteVersion(shortVersion: "2.1.3", version: "2.1.3", downloadURL: nil, sourceName: "Sparkle")
        for (version, channel) in [("2.1.3", ReleaseChannel.stable), ("2.1.4b10", .beta)] {
            let app = InstalledApp(name: "Antinote", bundleID: "com.chabomakers.Antinote", shortVersion: version,
                                   buildVersion: nil, path: URL(fileURLWithPath: "/tmp/\(version)/Antinote.app"),
                                   isMASApp: false, sparkleFeedURL: URL(string: "https://antinote.io/updates/appcast.xml"))
            let row = UpdateResult(app: app, remote: remote, status: .upToDate)
            #expect(ChangelogRecipeSelection.targetVersion(for: row) == version)
            #expect(ChangelogRecipeSelection.recipe(for: row)?.channel == channel)
        }
    }

    @Test func repeatedCumulativeDescriptionsStayInTheirVersion() throws {
        let recipe = try recipe("2.1.3")
        let html = """
        <h2>Antinote Version 2.1.3</h2>
        <p><strong>Release Date:</strong> September 16, 2026</p>
        <p>Turn it on and you'll be offered beta builds of upcoming versions before they ship.</p>
        <h2>Antinote Version 2.1.2</h2>
        <p><strong>Release Date:</strong> September 12, 2026</p>
        <p>This is a temporary hotfix for shortcuts (including &#8984;D) firing twice for some users on the first launch of 2.1.1.</p>
        </body>
        """
        let log = try #require(ChangelogService.parse(recipe, body: html + html))
        #expect(recipe.channel == .stable)
        #expect(log.entries.map(\.version) == ["2.1.3", "2.1.2"])
        #expect(log.entries[0].date == "September 16, 2026")
        #expect(log.entries[0].items.count == 1)
        #expect(log.entries[1].items.first?.contains("⌘D") == true)
    }

    @Test func betaBuildWithStablePlistSelectsEscapedBetaNotes() throws {
        let recipe = try recipe("2.1.4b10")
        let html = """
        &lt;h2&gt;Antinote Version 2.1.4b10 (beta)&lt;/h2&gt;
        &lt;p&gt;&lt;strong&gt;Release Date:&lt;/strong&gt; November 23, 2026&lt;/p&gt;
        &lt;h3&gt;New&lt;/h3&gt;
        &lt;ul&gt;&lt;li&gt;&lt;strong&gt;What's new&lt;/strong&gt; in Settings &amp;gt; Updates shows the notes for this version and every one before it.&lt;/li&gt;&lt;/ul&gt;
        &lt;/body&gt;
        """
        let log = try #require(ChangelogService.parse(recipe, body: html))
        #expect(recipe.source.path == "/updates/beta/appcast.xml")
        #expect(try self.recipe("2.1.4b10", offered: "2.1.4").channel == .stable)
        #expect(log.entries.map(\.version) == ["2.1.4b10"])
        #expect(log.entries[0].items == ["What's new in Settings > Updates shows the notes for this version and every one before it."])
    }
}
