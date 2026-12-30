import Foundation
import Testing

@testable import DuoUpdaterCore

struct AwesomeMacSparkleHistoryTests {
    @Test(arguments: [
        ("local.splat", "v1.0.21"),
        ("io.github.gitemre.devicehubpro", "v1.3.1"),
        ("dev.farol.Farol", "v0.75.0"),
        ("dev.pantafive.fader", "v0.23.0"),
        ("com.pantafive.stenografista", "v1.26.0"),
        ("com.chiranjeebhub.clipstack", "v1.3.3"),
        ("com.chiranjeebhub.clipstack", "v1.3"),
        ("com.bartuerdem.Bartu", "v1.3.1"),
        ("rs.in.olujic.dimmerly", "v1.5.1"),
        ("com.nikitaverba.Seawall", "v1.0.1"),
        ("com.wonderassembly.compositor", "v2.0"),
        ("com.wonderassembly.compositor", "v1.9.5"),
        ("app.amlun.sweep", "v0.12.0"),
        ("app.perch.mac", "v0.5.6"),
        ("app.voxcarrel.VoxCarrel", "v1.3.0"),
        ("com.cleanzo.app", "v0.7.1"),
        ("com.crissun.seven", "v0.24.1"),
        ("com.echovic.curlgo", "v0.2.2"),
        ("com.spotask.app", "v0.3.4"),
        ("dev.cresoedit.app", "v4.6.0"),
        ("dev.fedemas.keyameleon", "v0.10.0"),
        ("io.github.amlun.agentlens", "v0.3.1"),
    ])
    func stableHistoryExcludesUnflaggedCandidates(bundleID: String, tag: String) throws {
        let recipe = try #require(ChangelogRecipeRegistry.recipe(forBundleID: bundleID, channel: .stable))
        let body = #"""
        [
          {"tag_name":"\#(tag)-rc.1","prerelease":false,"draft":false,"published_at":"2026-11-30T08:00:00Z","body":"- Preview build"},
          {"tag_name":"\#(tag)","prerelease":false,"draft":false,"published_at":"2026-12-01T08:00:00Z","body":"## Fixes\n- Fixed a crash at startup"}
        ]
        """#
        let history = try #require(ChangelogService.parse(recipe, body: body))
        #expect(history.entries.map(\.version) == [String(tag.drop(while: { $0 == "v" }))])
    }

    @Test(arguments: [
        ("0.1.0", true), ("0.3.0", true), ("0.3.1", true), ("0.3.16", true),
        ("0.4.0", false), ("0.5.5", false), ("0.10.0", false), ("1.0.0", false),
    ])
    func perchKeepsDetectionAcrossTheSigningChange(version: String, manual: Bool) throws {
        let id = "app.perch.mac"
        let feed = try #require(SparkleFeedCatalog.feed(forBundleID: id, installedVersion: version))
        #expect(feed.absoluteString == "https://raw.githubusercontent.com/asafofer/perch-releases/main/appcast.xml")
        let app = InstalledApp(
            name: "Perch", bundleID: id, shortVersion: version, buildVersion: nil,
            path: URL(fileURLWithPath: "/Applications/ZZFixture-Perch.app"),
            isMASApp: false, sparkleFeedURL: feed)
        #expect((OneClickGateRegistry.withholding(app, offering: nil) != nil) == manual)
    }

    @Test func purrUsesInlineSparkleNotesBeforeTheReleasePage() throws {
        let id = "com.arunbrahma.purr"
        let app = InstalledApp(
            name: "Purr", bundleID: id, shortVersion: "0.0.1", buildVersion: "1",
            path: URL(fileURLWithPath: "/Applications/Purr.app"),
            isMASApp: false, sparkleFeedURL: nil)
        let feed = try #require(SparkleFeedCatalog.feed(forBundleID: id))
        let xml = """
        <rss xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
          <channel><item>
            <sparkle:version>2</sparkle:version>
            <sparkle:shortVersionString>0.0.2</sparkle:shortVersionString>
            <description sparkle:format="markdown"><![CDATA[
            - Edit selected text by voice.
            - Summarize meetings on device.
            - Add vocabulary for uncommon names.
            ]]></description>
            <enclosure url="https://example.org/Purr.dmg" type="application/octet-stream" />
          </item></channel>
        </rss>
        """
        let items = SparkleAppcastSource.parsedItems(Data(xml.utf8), feedURL: feed, bundleID: id)
        let notes = try #require(SparkleAppcastSource.structuredChangelog(from: items, bundleID: id))
        let remote = RemoteVersion(shortVersion: "0.0.2", version: "2", downloadURL: items.first?.enclosureURL,
                                   sourceName: "Sparkle", structuredChangelog: notes)
        let update = UpdateResult(app: app, remote: remote, status: .updateAvailable(latest: "0.0.2"))
        #expect(ChangelogRecipeSelection.recipe(for: update) == nil)
        #expect(update.remote?.structuredChangelog?.entries.first?.items == [
            "Edit selected text by voice.", "Summarize meetings on device.", "Add vocabulary for uncommon names.",
        ])

        let noFeedResponse = UpdateResult(app: app, remote: nil, status: .unknown)
        #expect(ChangelogRecipeSelection.fallbackPage(for: noFeedResponse).url?.absoluteString
                == "https://github.com/iamarunbrahma/purr/releases")
    }

    @Test func faderBeforeSparkleUsesVersionedDMG() throws {
        let id = "dev.pantafive.fader"
        // A catalog override would compare the old build 1 with 0.23.0 and hide this update.
        #expect(SparkleFeedCatalog.feed(forBundleID: id) == nil)
        let rule = try #require(GitHubReleaseRegistry.rules.first { $0.bundleID == id })
        let pattern = try #require(rule.installAssetPattern)
        let base = try #require(URL(string: "https://github.com/pantafive/fader/releases/download/v0.23.0/"))
        let files = ["Fader.dmg", "Fader-0.23.0-dSYM.zip", "Fader-0.23.0.dmg"]
        let assets = files.map { (name: $0, url: base.appendingPathComponent($0), size: nil as Int64?) }
        let selected = GitHubReleaseRule.installableAsset(from: assets, matching: pattern, preferring: .arm64)
        #expect(selected?.url.lastPathComponent == "Fader-0.23.0.dmg")
    }
}
