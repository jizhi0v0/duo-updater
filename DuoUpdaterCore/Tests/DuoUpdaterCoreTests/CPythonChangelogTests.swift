import Foundation
import Testing
@testable import DuoUpdaterCore

struct CPythonChangelogTests {
    // Trimmed from the 3.11.18 archive, including the preceding release.
    private static let html = """
    <main>
    <ul><li><a href="#python-3-11-18-final">Python 3.11.18 final</a></li></ul>
    <section id="python-3-11-18-final">
    <h2>Python 3.11.18 final<a class="headerlink" href="#python-3-11-18-final">¶</a></h2>
    <p><em>Release date: 2026-10-25</em></p>
    <section id="security"><h3>Security<a class="headerlink" href="#security">¶</a></h3>
    <ul class="simple"><li><p>Update bundled <a href="https://libexpat.github.io/">libexpat</a> to version 2.9.0.</p></li></ul>
    </section>
    <section id="library"><h3>Library<a class="headerlink" href="#library">¶</a></h3>
    <ul><li><p>Fix quoting of encoded words in <code>email</code>.</p></li></ul>
    </section></section>
    <section id="python-3-11-17-final">
    <h2>Python 3.11.17 final<a class="headerlink" href="#python-3-11-17-final">¶</a></h2>
    <p><em>Release date: 2026-10-01</em></p>
    <h3>Security<a class="headerlink" href="#id2">¶</a></h3>
    <ul><li><p>Fix a crash when formatting a <code>float</code>.</p>
    <p>Precision &gt; INT_MAX raises an exception.</p></li></ul>
    </section>
    <h2>Python 3.11.0 release candidate 2<a class="headerlink">¶</a></h2>
    <h3>Library</h3><ul><li>Release candidate notes</li></ul>
    <h2>Python 3.10.0 final<a class="headerlink">¶</a></h2>
    <ul><li>Prior minor line</li></ul>
    </main>
    """

    @Test func extractsTheFinalReleaseAndItsOwnCategories() throws {
        let archive = try #require(CPythonChangelog(version: "3.11.18"))
        let log = try #require(archive.parse(Self.html))
        #expect(log.entries.map(\.version) == ["3.11.18"])
        #expect(log.entries.first?.date == "2026-10-25")
        #expect(log.entries.first?.content == [
            .heading("Security"), .note("Update bundled libexpat to version 2.9.0."),
            .heading("Library"), .note("Fix quoting of encoded words in email."),
        ])
        let older = try #require(CPythonChangelog(version: "3.11.17"))
        let entry = try #require(older.parse(Self.html)?.entries.first)
        #expect(entry.version == "3.11.17")
        #expect(entry.date == "2026-10-01")
        #expect(entry.items == ["Fix a crash when formatting a float. Precision > INT_MAX raises an exception."])
        #expect(CPythonChangelog(version: "3.11.19")?.parse(Self.html) == nil)
    }

    @Test func managedHistoryKeepsTheInstalledAndCandidateOnTheirOwnLine() throws {
        let archive = try #require(CPythonChangelog.archive(installed: "3.11.17", latest: "3.11.18"))
        let log = try #require(archive.parse(Self.html, includeHistory: true))
        let relevant = try #require(CLIToolChangelog.relevant(log, installed: "3.11.17", latest: "3.11.18"))
        #expect(relevant.entries.map(\.version) == ["3.11.18", "3.11.17"])
        #expect(relevant.entries.last?.items.count == 1)
        #expect(archive.source.absoluteString == "https://docs.python.org/release/3.11.18/whatsnew/changelog.html")
        #expect(CPythonChangelog.archive(installed: "3.11.18", latest: "3.11.17")?.source == archive.source)

        let freeThreaded = try #require(CPythonChangelog.archive(installed: "3.11.17t", latest: "3.11.18t"))
        #expect(freeThreaded.source == archive.source)
        let variantLog = try #require(freeThreaded.parse(Self.html, includeHistory: true))
        #expect(CLIToolChangelog.relevant(variantLog, installed: "3.11.17t", latest: "3.11.18t")?
            .entries.map(\.version) == ["3.11.18t", "3.11.17t"])
    }

    @Test func keepsTheWholeNoteAroundANestedList() throws {
        // The 3.14.2 dataclasses entry contains two list items and a credit
        // paragraph inside the outer change item.
        let archive = try #require(CPythonChangelog(version: "3.14.2"))
        let entry = try #require(archive.parse("""
            <h2>Python 3.14.2 final</h2>
            <h3>Library</h3>
            <ul>
            <li><p>Fix two regressions in <code>dataclasses</code>.</p>
            <ul>
            <li><p>Handle an initializer without annotations.</p></li>
            <li><p>Handle fields missing from class annotations.</p></li>
            </ul>
            <p>Patch by Jelle Zijlstra.</p>
            </li>
            <li><p>Another release note.</p></li>
            </ul>
            """)?.entries.first)
        #expect(entry.items == [
            "Fix two regressions in dataclasses. Handle an initializer without annotations. "
                + "Handle fields missing from class annotations. Patch by Jelle Zijlstra.",
            "Another release note.",
        ])
    }

    @Test func keepsTheWholeParagraphForAReleaseWithoutNewChanges() throws {
        let archive = try #require(CPythonChangelog(version: "3.5.9"))
        let entry = try #require(archive.parse("""
            <h2>Python 3.5.9 final</h2>
            <p><em>Release date: 2019-11-01</em></p>
            <p>There were no new changes in version 3.5.9.
            The release corrected a problem with a cached <code>3.5.8</code> tarball.</p>
            """, includeHistory: true)?.entries.first)
        #expect(entry.version == "3.5.9")
        #expect(entry.items == [
            "There were no new changes in version 3.5.9. The release corrected a problem with a cached 3.5.8 tarball.",
        ])
    }

    @Test func groupsReleaseCandidatesUnderTheirMatchingFinalRelease() throws {
        let archive = try #require(CPythonChangelog(version: "3.14.5"))
        let html = """
            <h2>Python 3.14.5 final</h2>
            <p><em>Release date: 2026-05-10</em></p>
            <ul><li>Final release fix.</li></ul>
            <h2>Python 3.14.5 release candidate 1</h2>
            <h3>Core and Builtins</h3>
            <ul><li>Restore generational garbage collection.</li></ul>
            <h2>Python 3.14.4 final</h2>
            <ul><li>Prior patch fix.</li></ul>
            <h2>Python 3.14.4 release candidate 1</h2>
            <ul><li>Prior patch candidate fix.</li></ul>
            """
        let exact = try #require(archive.parse(html))
        #expect(exact.entries.map(\.version) == ["3.14.5"])
        let release = try #require(exact.entries.first)
        #expect(release.date == "2026-05-10")
        #expect(release.items == ["Final release fix.", "Restore generational garbage collection."])
        #expect(release.content == [
            .note("Final release fix."), .heading("Python 3.14.5 release candidate 1"),
            .heading("Core and Builtins"), .note("Restore generational garbage collection."),
        ])
        let history = try #require(archive.parse(html, includeHistory: true))
        #expect(history.entries.map(\.version) == ["3.14.5", "3.14.4"])
        #expect(history.entries.last?.items == ["Prior patch fix.", "Prior patch candidate fix."])
    }

    @Test func recognizesLegacyFinalHeadingsWithoutASuffix() throws {
        let archive = try #require(CPythonChangelog(version: "3.6.2"))
        let entry = try #require(archive.parse("""
            <h2>Python 3.6.2<a class="headerlink" href="#python-3-6-2">¶</a></h2>
            <p><em>Release date: 2017-07-17</em></p>
            <ul><li>No changes since release candidate 2</li></ul>
            <h2>Python 3.6.1</h2>
            <ul><li>Older patch changes.</li></ul>
            """)?.entries.first)
        #expect(entry.version == "3.6.2")
        #expect(entry.date == "2017-07-17")
        #expect(entry.items == ["No changes since release candidate 2"])
    }

    @Test func keepsPythonUnicodeEscapesLiteralWhileDecodingHTMLEntities() throws {
        let archive = try #require(CPythonChangelog(version: "3.12.4"))
        let entry = try #require(archive.parse(#"""
            <h2>Python 3.12.4 final</h2>
            <h3>Core &amp; Builtins</h3>
            <ul><li><p>Handle separators <code>\u2028</code> &amp; <code>\u2029</code>.</p></li></ul>
            """#)?.entries.first)
        let note = #"Handle separators \u2028 & \u2029."#
        #expect(entry.items == [note])
        #expect(entry.content == [.heading("Core & Builtins"), .note(note)])
    }

    @Test func pythonUpdatesDeferArchiveDownloadsUntilTheNotesPaneOpens() {
        let item = ManagedItem(
            descriptor: UvPythonAdapter.descriptor, root: "/uv", key: "cpython-3.11-macos-aarch64-none",
            name: "Python 3.11", installPath: "/uv/python", shape: .line,
            installed: "3.11.17", latestOverall: "3.11.18", notes: .cpython)
        let status = ManagedCheck.status(
            .init(item: item, vendorWouldUpgrade: true), root: nil, upgrade: nil, unpin: nil)
        #expect(status.state == .updateAvailable)
        #expect(!CLIToolChangelog.readsForBreaking(status))
    }

    @Test func managedCacheKeyFollowsTheArchiveEvenWhenTheCheckLosesItsCandidate() {
        let item = ManagedItem(
            descriptor: UvPythonAdapter.descriptor, root: "/uv", key: "cpython-3.11-macos-aarch64-none",
            name: "Python 3.11", installPath: "/uv/python", shape: .line, installed: "3.11.17", notes: .cpython)
        #expect(ManagedCheck.releaseNotesKey(item).hasSuffix("|3.11.17"))
        #expect(ManagedCheck.releaseNotesKey(item.with(latestOverall: "3.11.18")).hasSuffix("|3.11.18"))
    }

    private final class Document: URLProtocol, @unchecked Sendable {
        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
        override func startLoading() {
            guard let url = request.url else { return }
            let matches = url.absoluteString == "https://docs.python.org/release/3.11.17/whatsnew/changelog.html"
            let response = HTTPURLResponse(url: url, statusCode: matches ? 200 : 404, httpVersion: nil, headerFields: nil)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            if matches { client?.urlProtocol(self, didLoad: Data(CPythonChangelogTests.html.utf8)) }
            client?.urlProtocolDidFinishLoading(self)
        }
        override func stopLoading() {}
    }

    @Test func brewUsesTheUpstreamVersionAndKeepsItsOfficialPage() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [Document.self]
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let service = BrewFormulaReleaseService(session: URLSession(configuration: configuration), cacheDirectory: directory)
        let release = await service.release(for: "python@3.11", version: "3.11.17_2", token: nil)
        #expect(release.changelog?.entries.map(\.version) == ["3.11.17"])
        #expect(release.pageURL?.absoluteString == "https://docs.python.org/release/3.11.17/whatsnew/changelog.html")
        #expect(await service.cached(for: "python@3.11", version: "3.11.17_2") == release)
        #expect(BrewFormulaReleaseService.hasDedicatedNotes(for: "python"))
        #expect(BrewFormulaReleaseService.linksToOfficialNotes(for: "python@3.11"))
        #expect(!BrewFormulaReleaseService.hasCaskNotes(for: "python"))
        #expect(!BrewFormulaReleaseService.hasDedicatedNotes(for: "other/tap/python@3.11"))
        #expect(!BrewFormulaReleaseService.prefetchesUncachedNotes(for: "python"))
        #expect(!BrewFormulaReleaseService.prefetchesUncachedNotes(for: "python@3.11"))
        #expect(BrewFormulaReleaseService.prefetchesUncachedNotes(for: "curl"))
    }
}
