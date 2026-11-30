import Foundation
import Testing
@testable import DuoUpdaterCore

struct BrewQEMUChangelogTests {
    @Test func selectsTheOfficialAnnouncementForTheExactPatch() throws {
        let qemu = try #require(BrewQEMUChangelog(version: "11.1.3"))
        let index = """
        <a href="msg01999.html">[Stable-11.1.3 1/99] First patch</a>
        <a href="msg00999.html">Re: [ANNOUNCE] QEMU 11.1.3 Stable released</a>
        <a href="msg00460.html">[ANNOUNCE] QEMU 11.1.3 Stable released</a>
        <a href="msg00462.html">[ANNOUNCE] QEMU 11.1.30 Stable released</a>
        <a href="https://example.org/msg00450.html">[ANNOUNCE] QEMU 11.1.3 Stable released</a>
        """
        #expect(qemu.messageFilename(in: index) == "msg00460.html")
        #expect(try #require(BrewQEMUChangelog(version: "11.1.4")).messageFilename(in: index) == nil)
        let mail = """
        <h2>[ANNOUNCE] QEMU 11.1.3 Stable released</h2>
        <pre>Hi everyone,

        Changelog (stable-11.1-hash master-hash Author Name: Commit-Subject):

        005c61c0ef6 Michael Tokarev:
         Update version for 11.1.3 release
        8bee8b3dffa fe0f4a5a57 Philippe Mathieu-Daudé:
         Make a change on ARM &amp; PPC
        without touching the other targets.
        23b370b21cc ab6579bf73 Peter Maydell:
         Correct register range checking
        </pre>
        """
        let log = try #require(qemu.announcementNotes(mail))
        #expect(log.entries.first?.version == "11.1.3")
        #expect(log.entries.first?.items == [
            "Make a change on ARM & PPC without touching the other targets.",
            "Correct register range checking",
        ])
        #expect(qemu.announcementNotes(mail.replacingOccurrences(of: "11.1.3", with: "11.1.30")) == nil)
    }

    @Test func parsesSeriesReleaseHighlightsAndHandlesMonthBoundary() throws {
        let qemu = try #require(BrewQEMUChangelog(version: "11.1.0"))
        let feed = """
        <entry><id>/2026/04/22/qemu-11-0-0</id></entry>
        <entry><id>/2026/09/01/qemu-11-1-01</id></entry>
        <entry><id>/2026/08/11/qemu-11-1-0</id></entry>
        """
        #expect(qemu.blogPage(in: feed)?.absoluteString == "https://www.qemu.org/2026/08/11/qemu-11-1-0/")
        let html = """
        <h1>QEMU version 11.1.0 released</h1>
        <div class="posted">11 Aug 2026</div>
        </header>
        <p>Highlights include:</p>
        <ul><li>UFS support</li><li>GUI improvements</li></ul>
        <ul><li>Sidebar navigation</li></ul>
        """
        let log = try #require(qemu.blogNotes(html))
        #expect(log.entries.first?.version == "11.1.0")
        #expect(log.entries.first?.date == "11 Aug 2026")
        #expect(log.entries.first?.items == ["UFS support", "GUI improvements"])
        #expect(BrewQEMUChangelog(version: "11.1.0/elsewhere") == nil)
        #expect(BrewQEMUChangelog.archiveMonths(try #require(ReleaseDate.parse("Sat, 31 Oct 2026 21:38:50 GMT"))) == ["2026-10", "2026-11"])
        #expect(BrewQEMUChangelog.archiveMonths(try #require(ReleaseDate.parse("Thu, 29 Oct 2026 01:20:05 GMT"))) == ["2026-10"])
        #expect(BrewFormulaReleaseService.hasDedicatedNotes(for: "qemu"))
        #expect(!BrewFormulaReleaseService.prefetchesUncachedNotes(for: "qemu"))
    }
}
