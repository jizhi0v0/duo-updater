import Foundation
import Testing

@testable import DuoUpdaterCore

@Suite struct TaskPaperRecipeTests {
    private static let sourceURL = "https://www.hogbaysoftware.com/taskpaper/releases/index.xml"
    private static let directID = "com.hogbaysoftware.TaskPaper3.direct"

    @Test func stableProbeUsesTheMatchingOfficialDownload() async throws {
        let recipe = try #require(com_hogbaysoftware_TaskPaper3_direct.set.probes.first)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [ReleaseFixture.self]
        let source = VendorProbeSource(
            recipes: [recipe], session: URLSession(configuration: configuration))

        let offered = try await source.latestVersion(for: Self.app(version: "3.9.3"))
        let remote = try #require(offered)
        #expect(remote.shortVersion == "3.9.4")
        #expect(remote.downloadURL?.absoluteString ==
            "https://downloads.hogbaysoftware.com/taskpaper/releases/487.dmg")
        #expect(remote.vendorInstallerKind == .dmg)

        // A mislabeled Preview copy with the direct ID must still miss the stable probe.
        #expect(try await source.latestVersion(for: Self.app(version: "3.9.4 Preview")) == nil)
        #expect(try await source.latestVersion(for: Self.app(
            version: "3.9.3", bundleID: "com.hogbaysoftware.TaskPaper3")) == nil)
    }

    @Test func aPreviewOnlyFeedDoesNotSupplyAStableVersion() throws {
        let recipe = try #require(com_hogbaysoftware_TaskPaper3_direct.set.probes.first)
        #expect(VendorProbeRecipe.extractVersion(from: Self.previewItem, pattern: recipe.versionPattern) == nil)
    }

    @Test func thePreviewBundleUsesItsOwnAppcastNotes() throws {
        let feed = try #require(URL(string: Self.sourceURL))
        let installed = Self.app(version: "3.10", build: "488", sparkleFeed: feed)
        let items = SparkleAppcastSource.parsedItems(
            Data(Self.appcast.utf8), feedURL: feed, bundleID: installed.bundleID)
        #expect(SparkleAppcastSource.channel(ofInstalled: installed, in: items) == "preview")
        #expect(ChangelogRecipeSelection.recipe(for: UpdateResult(app: installed, remote: nil, status: .unknown)) == nil)
    }

    @Test func currentReleaseNotesReadStableBelowThePreview() throws {
        let recipe = try #require(ChangelogRecipeRegistry.recipe(
            forBundleID: Self.directID, channel: .stable, version: "3.9.4"))
        let entries = try #require(ChangelogExtractor.extract(from: Self.html, using: recipe)).entries
        #expect(entries.map(\.version) == ["3.9.4"])
        #expect(entries.first?.date == "06 Nov 2025")
        #expect(entries.first?.items == ["Require macOS 11", "Fixed crash on macOS 26.1"])
        #expect(ChangelogRecipeRegistry.recipe(
            forBundleID: Self.directID, channel: .preview, version: "3.10") == nil)
    }

    @Test func archivedReleaseNotesRetainVersionsAndHistoricalSections() throws {
        let recipe = try #require(ChangelogRecipeRegistry.recipe(
            forBundleID: Self.directID, channel: .stable, version: "3.9.3"))
        let entries = try #require(ChangelogExtractor.extract(from: Self.history, using: recipe)).entries
        #expect(entries.map(\.version) == ["3.9.3", "3.5", "3"])
        #expect(entries.first?.date == "November 12, 2024")
        #expect(entries.first?.items == ["Fixed text selection drawing glitches"])
        #expect(entries.first { $0.version == "3.5" }?.content == [
            .heading("App"),
            .note("New Icon, thanks @sdw!"),
            .heading("Sidebar"),
            .note("Added Projects, Searches, and Tags sections"),
        ])
    }

    private static func app(
        version: String, bundleID: String = directID, build: String = "484", sparkleFeed: URL? = nil
    ) -> InstalledApp {
        InstalledApp(
            name: "TaskPaper", bundleID: bundleID, shortVersion: version, buildVersion: build,
            path: URL(fileURLWithPath: "/Applications/ZZFixture-TaskPaper.app"), isMASApp: false,
            sparkleFeedURL: sparkleFeed, releaseChannel: .stable)
    }

    private final class ReleaseFixture: URLProtocol, @unchecked Sendable {
        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

        override func startLoading() {
            guard let url = request.url, url.absoluteString == TaskPaperRecipeTests.sourceURL,
                  let response = HTTPURLResponse(
                      url: url, statusCode: 200, httpVersion: nil,
                      headerFields: ["Content-Type": "application/xml"])
            else {
                client?.urlProtocol(self, didFailWithError: URLError(.unsupportedURL))
                return
            }
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(TaskPaperRecipeTests.appcast.utf8))
            client?.urlProtocolDidFinishLoading(self)
        }

        override func stopLoading() {}
    }

    private static let previewItem = #"""
        <item>
          <sparkle:version>488</sparkle:version>
          <sparkle:channel>preview</sparkle:channel>
          <sparkle:shortVersionString>3.10</sparkle:shortVersionString>
          <sparkle:minimumSystemVersion>27.0</sparkle:minimumSystemVersion>
          <sparkle:releaseNotesLink>https://www.hogbaysoftware.com/taskpaper/releases/488.html</sparkle:releaseNotesLink>
          <enclosure url="https://downloads.hogbaysoftware.com/taskpaper/releases/488.dmg" length="5924230" type="application/octet-stream"/>
        </item>
        """#

    private static let appcast = """
        <rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
        <channel>
        \(previewItem)
        <item>
          <sparkle:version>487</sparkle:version>
          <sparkle:shortVersionString>3.9.4</sparkle:shortVersionString>
          <sparkle:minimumSystemVersion>11.5</sparkle:minimumSystemVersion>
          <enclosure url="https://downloads.hogbaysoftware.com/taskpaper/releases/487.dmg" length="4740572" type="application/octet-stream"/>
        </item>
        </channel>
        </rss>
        """

    // Trimmed release list and linked history from the current Hog Bay site.
    private static let preview = #"""
        <li class="releaselist-item" data-sparkle-version="488">
          <a class="releaselist-download" href="https://downloads.hogbaysoftware.com/taskpaper/releases/488.dmg">TaskPaper 3.10 (Preview) (488)</a>
          <time class="releaselist-date" datetime="2026-12-07">07 Dec 2026</time>
          <ul><li>Added file attachments with optional previews</li></ul>
        </li>
        """#

    private static let html = """
        <main class="releases">
        <h1>TaskPaper 3 Releases</h1>
        <ul reversed class="releaselist icon-list">
        \(preview)
        <li class="releaselist-item" data-sparkle-version="487">
          <a class="releaselist-download" href="https://downloads.hogbaysoftware.com/taskpaper/releases/487.dmg">TaskPaper 3.9.4 (487)</a>
          <time class="releaselist-date" datetime="2025-11-06">06 Nov 2025</time>
          <ul><li>Require macOS 11</li><li>Fixed crash on macOS 26.1</li></ul>
        </li>
        </ul>
        <p>Notes for TaskPaper 3.0 through 3.9.3 are in the <a href="history/">release history</a>.</p>
        </main>
        """

    private static let history = #"""
        <h1>TaskPaper Release History</h1>
        <h2>TaskPaper 3.9.3</h2>
        <p><em>November 12, 2024</em> · <a href="TaskPaper-3.9.3.dmg">Download</a></p>
        <ul><li>Fixed text selection drawing glitches</li></ul>
        <h2>TaskPaper 3.5</h2>
        <p><em>October 11, 2016</em> · <a href="TaskPaper-3.5.dmg">Download</a></p>
        <p>App</p>
        <ul><li>New Icon, thanks @sdw!</li></ul>
        <p>Sidebar</p>
        <ul><li>Added Projects, Searches, and Tags sections</li></ul>
        <h2>TaskPaper 3</h2>
        <p><em>March 16, 2016</em></p>
        <ul><li>Completely rewritten app</li></ul>
        </main>
        """#
}
