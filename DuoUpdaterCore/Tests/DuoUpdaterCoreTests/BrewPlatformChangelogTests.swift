import Foundation
import Testing
@testable import DuoUpdaterCore

@Suite struct BrewPlatformChangelogTests {
    @Test func cmakeUsesOnlyTheRequestedSeriesOrUpdate() throws {
        let html = """
        <section id="cmake-4-5-release-notes">
        <h1><a class="toc-backref" href="#id2">CMake 4.5 Release Notes</a><a class="headerlink" href="#cmake-4-5-release-notes">¶</a></h1>
        <nav class="contents"><ul><li><a href="#updates">Updates</a></li></ul></nav>
        <h2><a class="toc-backref" href="#id3">New Features</a><a class="headerlink" href="#new-features">¶</a></h2>
        <ul><li><p>Add install preparation targets.</p></li></ul>
        <section id="updates">
        <h2><a class="toc-backref" href="#id4">Updates</a><a class="headerlink" href="#updates">¶</a></h2>
        <section id="id1">
        <h3><a class="toc-backref" href="#id5">4.5.1</a><a class="headerlink" href="#id1">¶</a></h3>
        <ul><li><p>Restore compatibility of <code>CUDA::</code> targets.</p></li></ul>
        </section>
        <section id="id2">
        <h3><a class="toc-backref" href="#id6">4.5.10</a><a class="headerlink" href="#id2">¶</a></h3>
        <ul><li><p>Another update.</p></li></ul>
        </section>
        </section>
        </section>
        <div class="clearer"></div><ul><li>Documentation navigation</li></ul>
        </body>
        """
        let point = try #require(BrewCLIChangelog.cmake.document(version: "4.5.1"))
        #expect(point.source.absoluteString == "https://cmake.org/cmake/help/v4.5/release/4.5.html")
        #expect(point.page.fragment == "updates")
        let pointEntry = try #require(point.parse(html)?.entries.first)
        #expect(pointEntry.version == "4.5.1")
        #expect(pointEntry.items == ["Restore compatibility of CUDA:: targets."])
        #expect(point.parse(html.replacingOccurrences(of: ">4.5.1</a>", with: ">4.5.3</a>")) == nil)

        let initial = try #require(BrewCLIChangelog.cmake.document(version: "4.5.0"))
        let initialEntry = try #require(initial.parse(html)?.entries.first)
        #expect(initialEntry.version == "4.5.0")
        #expect(initialEntry.content == [.heading("New Features"), .note("Add install preparation targets.")])
        #expect(initial.parse(html.replacingOccurrences(of: "CMake 4.5 Release Notes", with: "CMake 4.4 Release Notes")) == nil)
    }

    @Test func imageMagickSelectsTheFullDashedVersion() throws {
        let markdown = """
        ## [7.1.2-360](https://github.com/ImageMagick/ImageMagick/compare/7.1.2-359...7.1.2-360) - 2026-12-02
        - Prefix match trap.

        ## [7.1.2-36](https://github.com/ImageMagick/ImageMagick/compare/7.1.2-35...7.1.2-36) - 2026-11-16
        ### Merged
        - Improve the vertical resize filter.
        ### Fixed
        - Preserve indexed colors.

        ## [7.1.2-35](https://github.com/ImageMagick/ImageMagick/compare/7.1.2-34...7.1.2-35) - 2026-10-31
        - Earlier release.
        """
        let document = try #require(BrewCLIChangelog.imagemagick.document(version: "7.1.2-36"))
        let log = try #require(document.parse(markdown.replacingOccurrences(of: "\n", with: "\r\n")))
        let entry = try #require(log.entries.first)
        #expect(document.page.absoluteString == "https://imagemagick.org/changelog/")
        #expect(log.itemSyntax == .markdown)
        #expect(entry.version == "7.1.2-36")
        #expect(entry.date == "2026-11-16")
        #expect(entry.content == [
            .heading("Merged"), .note("Improve the vertical resize filter."),
            .heading("Fixed"), .note("Preserve indexed colors."),
        ])
        let absent = try #require(BrewCLIChangelog.imagemagick.document(version: "7.1.2-3"))
        #expect(absent.parse(markdown) == nil)
        #expect(BrewCLIChangelog.imagemagick.document(version: "7.1.2-36/other") == nil)
    }

    @Test func zigUsesTheExactPatchAnnouncementAndDoesNotShowSeriesNotes() throws {
        let document = try #require(BrewCLIChangelog.zig.document(version: "0.17.1"))
        #expect(document.source.absoluteString == "https://ziglang.org/news/0.17.1-released/")
        #expect(document.notFoundPage?.absoluteString == "https://ziglang.org/download/")
        #expect(document.missingNotesPage == document.notFoundPage)
        let html = """
        <h1 class="title">0.17.1 Released</h1>
        <h3>November 03, 2026</h3>
        <p>This patch fixes <a href="https://codeberg.org/ziglang/zig/issues">reported regressions</a>.</p>
        <p><a href="https://ziglang.org/download/#release-0.17.1">Download & Documentation</a></p>
        <div><p>News footer</p></div>
        </body>
        """
        let log = try #require(document.parse(html))
        let entry = try #require(log.entries.first)
        #expect(entry.version == "0.17.1")
        #expect(entry.date == "November 03, 2026")
        #expect(entry.items == ["This patch fixes reported regressions."])
        #expect(document.parse(html.replacingOccurrences(of: "0.17.1 Released", with: "0.17.0 Release Notes")) == nil)
    }

    @Test func zigReadsTechnicalSectionsFromFullReleaseNotes() throws {
        let document = try #require(BrewCLIChangelog.zig.document(version: "0.17.0"))
        #expect(document.source.absoluteString == "https://ziglang.org/download/0.17.0/release-notes.html")
        let historical = try #require(BrewCLIChangelog.zig.document(version: "0.15.1"))
        #expect(historical.source.absoluteString == "https://ziglang.org/download/0.15.1/release-notes.html")
        let html = """
        <h1>0.17.0 Release Notes</h1>
        <p>Donate to the Zig Software Foundation.</p>
        <h2 id="Table-of-Contents"><a href="#toc-Table-of-Contents">Table of Contents</a> <a class="hdr" href="#Table-of-Contents">§</a></h2>
        <ul><li><a href="#Language-Changes">Language Changes</a></li></ul>
        <h2 id="Language-Changes"><a href="#toc-Language-Changes">Language Changes</a> <a class="hdr" href="#Language-Changes">§</a></h2>
        <h3 id="bitCast"><a href="#toc-bitCast"><code>@bitCast</code> changes</a> <a class="hdr" href="#bitCast">§</a></h3>
        <p>Document the new behavior.</p>
        <ul><li>Clarify the accepted types.</li></ul>
        <h2 id="Roadmap"><a href="#toc-Roadmap">Roadmap</a> <a class="hdr" href="#Roadmap">§</a></h2>
        <p>Planned for the next release.</p>
        </body>
        """
        let log = try #require(document.parse(html))
        let entry = try #require(log.entries.first)
        #expect(entry.content == [
            .heading("Language Changes"), .heading("@bitCast changes"), .note("Document the new behavior."),
            .note("Clarify the accepted types."),
        ])
        #expect(historical.parse(html) == nil)
    }

    @Test func binutilsDecodesTaggedBinaryUtilitiesNotes() throws {
        let news = """
        -*- text -*-

        Changes in 2.47:

        * The x86 disassembler accepts a command-line option
          to annotate immediate values.

        * Objdump and readelf now have a --debug-dir=<DIR> option.

        Changes in 2.46:

        * An earlier change.
        """
        let document = try #require(BrewCLIChangelog.binutils.document(version: "2.47"))
        #expect(document.source.absoluteString == "https://gnu.googlesource.com/binutils-gdb/+/refs/tags/binutils-2_47/binutils/NEWS?format=TEXT")
        #expect(document.page.query == nil)
        let encoded = Data(news.utf8).base64EncodedString() + "\n"
        let log = try #require(document.parse(encoded))
        let entry = try #require(log.entries.first)
        #expect(entry.version == "2.47")
        #expect(entry.title == "Binary Tools (binutils)")
        #expect(entry.items == [
            "The x86 disassembler accepts a command-line option to annotate immediate values.",
            "Objdump and readelf now have a --debug-dir=<DIR> option.",
        ])
        #expect(document.parse(news) == nil)

        let point = try #require(BrewCLIChangelog.binutils.document(version: "2.46.1"))
        #expect(point.parse(encoded) == nil)
        #expect(point.missingNotesPage?.absoluteString == "https://sourceware.org/pipermail/binutils/2026-June/149568.html")
        let initial = try #require(BrewCLIChangelog.binutils.document(version: "2.46.0"))
        #expect(initial.page.path.contains("binutils-2_46/binutils/NEWS"))
        #expect(initial.parse(encoded)?.entries.first?.items == ["An earlier change."])
    }
}
