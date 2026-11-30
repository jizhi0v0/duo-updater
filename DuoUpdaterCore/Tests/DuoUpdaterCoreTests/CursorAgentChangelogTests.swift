import Foundation
import Testing
@testable import DuoUpdaterCore

@Suite struct CursorAgentChangelogTests {
    private static let feed = Data("""
        <rss version="2.0" xmlns:notes="http://purl.org/rss/1.0/modules/content/">
          <channel>
            <item>
              <title>Cursor CLI: v2026.11.17</title>
              <category>cli</category>
              <pubDate>2026-11-17</pubDate>
              <notes:encoded><![CDATA[<h3>Agent</h3><ul><li>Earlier fix.</li></ul>]]></notes:encoded>
            </item>
            <item>
              <title>Cursor CLI: v2026.11.19</title>
              <category>Cursor CLI</category>
              <category domain="https://cursor.com/docs/release-notes">cli</category>
              <pubDate>Thu, 19 Nov 2026 00:00:00 GMT</pubDate>
              <description>A summary, without the full details.</description>
              <notes:encoded><![CDATA[
                <h3>Security</h3><ul><li><strong>Verify updates.</strong> Check each package.</li></ul>
                <h3>Fixes</h3><ul><li>Read <code>agent --help</code> &amp; the docs.</li></ul>
              ]]></notes:encoded>
            </item>
            <item>
              <title>Cursor CLI: v2026.11.21</title>
              <category>ide</category>
              <notes:encoded><![CDATA[<ul><li>IDE note.</li></ul>]]></notes:encoded>
            </item>
            <item>
              <title>Cursor SDK: v2026.11.23</title>
              <category>cli</category>
              <notes:encoded><![CDATA[<ul><li>SDK note.</li></ul>]]></notes:encoded>
            </item>
            <item>
              <title>Cursor CLI: v2026.11.24</title>
              <category>cli</category>
              <pubDate>Tue, 24 Nov 2026 00:00:00 GMT</pubDate>
              <notes:encoded>&lt;ul&gt;&lt;li&gt;Later fix.&lt;/li&gt;&lt;/ul&gt;</notes:encoded>
            </item>
          </channel>
        </rss>
        """.utf8)

    @Test func readsFullCLIEntriesInDateOrder() throws {
        let notes = try #require(CursorAgentChangelog.parse(Self.feed))
        #expect(notes.entries.map(\.version) == ["v2026.11.24", "v2026.11.19", "v2026.11.17"])
        #expect(notes.entries.last?.date == "2026-11-17")
        let entry = try #require(notes.entries.first { $0.version == "v2026.11.19" })
        #expect(entry.date == "2026-11-19")
        #expect(entry.items == ["Verify updates. Check each package.", "Read agent --help & the docs."])
        #expect(entry.content == [
            .heading("Security"), .note("Verify updates. Check each package."),
            .heading("Fixes"), .note("Read agent --help & the docs.")
        ])
        #expect(notes.entries.first?.items == ["Later fix."])
        #expect(CursorAgentChangelog.parse(Data("<html><body>Error</body></html>".utf8)) == nil)
    }

    @Test func selectsByDateWithoutRelabelingNotesAsBuilds() async throws {
        let notes = try #require(CursorAgentChangelog.parse(Self.feed))
        let box = try CursorAgentSandbox()
        try box.install("2026.11.17-aaaaaaa")
        let update = try await CursorAgentTests.status(box, latest: "2026.11.19-abcdef0")
        #expect(CLIToolChangelog.readsForBreaking(update))
        let updateBounds = update.releaseNotesVersionBounds
        let unseen = CLIToolChangelog.relevant(notes, installed: updateBounds.installed, latest: updateBounds.latest,
                                               minimum: 0)
        #expect(unseen?.entries.map(\.version) == ["v2026.11.19"])

        // The installer can be ahead of the notes, including with the build
        // already installed. Show dated history up to the build's day.
        let build = "2026.11.22-e9042b2"
        try box.install(build)
        let current = try await CursorAgentTests.status(box, latest: build)
        let currentBounds = current.releaseNotesVersionBounds
        let history = CLIToolChangelog.relevant(notes, installed: currentBounds.installed, latest: currentBounds.latest)
        #expect(history?.entries.map(\.version) == ["v2026.11.19", "v2026.11.17"])

        // A different commit on the same day is an update, but the date heading
        // cannot identify which build the notes cover.
        try box.install("2026.11.19-abcdef0")
        let sameDay = try await CursorAgentTests.status(box, latest: "2026.11.19-0000001")
        let sameDayBounds = sameDay.releaseNotesVersionBounds
        #expect(sameDay.state == .updateAvailable)
        #expect(!CLIToolChangelog.readsForBreaking(sameDay))
        #expect(CLIToolChangelog.relevant(notes, installed: sameDayBounds.installed, latest: sameDayBounds.latest,
                                          minimum: 0) == nil)
    }

    @Test func providerFetchesTheOfficialFeed() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [FeedProtocol.self]
        let provider = CursorAgentProvider(notesSession: URLSession(configuration: config))
        let box = try CursorAgentSandbox()
        try box.install()
        let status = try await CursorAgentTests.status(box)
        let notes = try await provider.releaseNotes(for: status, force: true)
        #expect(notes.entries.map(\.version) == ["v2026.11.24", "v2026.11.19", "v2026.11.17"])
    }

    private final class FeedProtocol: URLProtocol, @unchecked Sendable {
        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

        override func startLoading() {
            let url = URL(string: "https://cursor.com/docs/release-notes/rss.xml")!
            #expect(request.url == url)
            #expect(request.cachePolicy == .reloadIgnoringLocalCacheData)
            let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: CursorAgentChangelogTests.feed)
            client?.urlProtocolDidFinishLoading(self)
        }

        override func stopLoading() {}
    }
}
