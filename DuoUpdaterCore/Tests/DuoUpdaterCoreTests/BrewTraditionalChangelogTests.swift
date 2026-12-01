import Foundation
import Testing
@testable import DuoUpdaterCore

struct BrewTraditionalChangelogTests {
    struct Sample: Sendable {
        let formula: BrewCLIChangelog
        let version: String
        let date: String?
        let items: [String]
        var content: [Changelog.Entry.Block] = []
        let text: String
    }

    private static let pangoNotes = """
        Overview of changes in 1.58.2, 05-08-2026
        =========================================

        * No changes

        Overview of changes in 1.58.1, 03-08-2026
        =========================================

        * Require harfbuzz 11
        * Require glib 2.88
        """

    // Use adjacent releases with the same numeric prefix to exercise both
    // matching the requested header and stopping at the next release.
    static let samples: [Sample] = [
        .init(formula: .glib, version: "2.90.2", date: "2026-11-25",
              items: ["Various security fixes", "#4078 Deadlock getting various singletons during `GNetworkMonitorNetlink.can_reach_async()` with `GProxyResolverGnome` (Thomas Hebb)",
                      "Portuguese (Hugo Carvalho)"],
              content: [.note("Various security fixes"), .heading("Bugs fixed"),
                        .note("#4078 Deadlock getting various singletons during `GNetworkMonitorNetlink.can_reach_async()` with `GProxyResolverGnome` (Thomas Hebb)"),
                        .heading("Translation updates"), .note("Portuguese (Hugo Carvalho)")], text: """
              Overview of changes in GLib 2.90.2, 2026-11-25
              ==============================================

              * Various security fixes

              * Bugs fixed:
                - #4078 Deadlock getting various singletons during
                  `GNetworkMonitorNetlink.can_reach_async()` with `GProxyResolverGnome`
                  (Thomas Hebb)

              * Translation updates:
                - Portuguese (Hugo Carvalho)
              """),
        .init(formula: .gdkPixbuf, version: "2.44.8", date: nil,
              items: ["glycin: Support x-/y-dpi options for png, tiff and jpeg", "Translation updates"], text: """
              2.44.8
              ======

              - glycin: Support x-/y-dpi options for png, tiff and jpeg
              - Translation updates

              2.44.7
              ===
              - glycin: Fix the build on 32bit
              """),
        .init(formula: .gdkPixbuf, version: "2.40.0", date: nil,
              items: ["Allow creating a GdkPixbuf instance without any property [Federico Mena Quintero, #91]"], text: """
              2.40.0 (stable)
              ===

               - Allow creating a GdkPixbuf instance without any property [Federico Mena
                 Quintero, #91]
              """),
        .init(formula: .gdkPixbuf, version: "2.43.2", date: nil,
              items: ["Like this: meson configure -Dpng=disabled Note that this change has some potential for fallout."], text: """
              2.43.2 (development)
              ===

              - Like this:

                meson configure -Dpng=disabled

                Note that this change has some potential for fallout.
              """),
        .init(formula: .pango, version: "1.55.0", date: "26-11-2024",
              items: ["Support Unicode 16"], text: """
              Overview of changes in 1.55, 26-11-2024
              =======================================
              - Support Unicode 16
              """),
        .init(formula: .pango, version: "1.40.14", date: nil,
              items: ["Fix char break problem introduced in 1.40.13 (#789625)", "Add tests for char breaking"], text: """
              Overview of changes between 1.40.13 and 1.40.14
              ===============================================
              - Fix char break problem introduced in 1.40.13 (#789625)
              - Add tests for char breaking
              """),
        .init(formula: .pango, version: "1.56.0", date: "09-01-2025",
              items: ["Support setting font features in font descriptions"], text: """
              Overview of changes in 1.56.0, 09-01-2025
              - Support setting font features in font descriptions
              """),
        .init(formula: .pango, version: "1.58.2", date: "05-08-2026", items: ["No changes"], text: pangoNotes),
        .init(formula: .pango, version: "1.58.1", date: "03-08-2026",
              items: ["Require harfbuzz 11", "Require glib 2.88"], text: pangoNotes),
        .init(formula: .librsvg, version: "2.63.4", date: nil,
              items: ["Read the EXIF orientation and apply image-orientation. In some cases set the style on the image element.",
                      "Honor the <image> tag."], text: """
              Version 2.63.40
              ===============

              - Later release

              Version 2.63.4
              ==============

              librsvg crate version 2.63.3

              - Read the EXIF orientation and apply
                image-orientation.

                In some cases set the style on the image element.

              * Honor the <image> tag.

              Version 2.63.3
              ==============

              - Earlier release
              """),
        .init(formula: .librsvg, version: "2.58.0", date: nil,
              items: ["Raster decoding now uses Rust codecs.", "Handle an extra CSS length unit."],
              content: [.note("Raster decoding now uses Rust codecs."),
                        .heading("New features since 2.57.0 (details in the prerelease notes)"),
                        .note("Handle an extra CSS length unit.")], text: """
              Version 2.58.0
              ==============

              Raster decoding now uses
              Rust codecs.

              New features since 2.57.0 (details in
              the prerelease notes):

              - Handle an extra CSS length unit.
              """),
        .init(formula: .librsvg, version: "2.63.2", date: nil,
              items: ["librsvg crate version 2.63.2"], text: """
              Version 2.63.2
              ==============

              librsvg crate version 2.63.2

              Version 2.63.1
              ==============

              Earlier release details.
              """),
        .init(formula: .wget, version: "1.25.0", date: "2024-11-10",
              items: ["[Breaking change] Retire shorthand URLs.",
                      "Retain literal <source> tags in notes."], text: """
              GNU Wget NEWS

              * Noteworthy changes in release 1.25.01 (2026-12-01) [stable]

              ** Later release

              * Noteworthy changes in release 1.25.0 (2024-11-10) [stable]

              ** [Breaking change] Retire
                 shorthand URLs.

              ** Retain literal <source> tags in notes.

              * Changes in Wget 1.21

              ** Earlier release
              """),
        .init(formula: .wget, version: "1.21", date: nil,
              items: ["Improve the translations."], text: """
              * Noteworthy changes in release 1.21.1 (2021-01-09)

              ** Later release

              * Changes in Wget 1.21

              ** Improve the translations.
              """),
        .init(formula: .inetutils, version: "2.8", date: "2026-04-29",
              items: ["telnet: Drop everything related to TN3270. The code did not build (several missing required header files).",
                      "inetd: Adds new --foreground parameter to avoid forking."], text: """
              # Noteworthy changes in release 2.80 (2026-05-01) [stable]

              ** Later release

              # Noteworthy changes in release 2.8 (2026-04-29) [stable]

              ** telnet: Drop everything related to TN3270.
              The code did not build (several missing required header files).

              ** inetd: Adds new --foreground parameter to avoid forking.

              # Noteworthy changes in release 2.7 (2025-12-14) [stable]

              ** Earlier release
              """),
        .init(formula: .inetutils, version: "2.5", date: "2023-12-29",
              items: ["ping6: Support RFC 4443 ICMPv6 destination unreachable messages.",
                      "Various bugs fixes, internal improvements and clean ups."], text: """
              * Noteworthy changes in release 2.5 (2023-12-29) [stable]

              ** ping6

              *** Support RFC 4443 ICMPv6 destination unreachable messages.

              ** Various bugs fixes, internal improvements and clean ups.

              * Noteworthy changes in release 2.4 (2022-10-25) [stable]

              ** Earlier release
              """),
        .init(formula: .inetutils, version: "2.4", date: "2022-10-25",
              items: ["ftp: Avoid crash caused by heap buffer overflow.", "ftp: Avoid crash caused by NULL pointer dereference."],
              text: """
              * Noteworthy changes in release 2.4 (2022-10-25) [stable]

              ** ftp

              *** Avoid crash caused by heap buffer overflow.

              *** Avoid crash caused by NULL pointer dereference.
              """),
        .init(formula: .inetutils, version: "2.2", date: "2021-09-01",
              items: ["logger, rlogind: Code for non-getaddrinfo removed."], text: """
              * Noteworthy changes in release 2.2 (2021-09-01) [stable]

              ** logger
              ** rlogind

              Code for non-getaddrinfo removed.
              """),
        .init(formula: .inetutils, version: "2.0", date: "2021-02-05",
              items: ["tftpd: Add LOG_NDELAY to openlog(). The file descriptor for logging must be active before chrooting happens.",
                      "Improved documentation, self-tests and build environment."], text: """
              * Noteworthy changes in release 2.0 (2021-02-05) [stable]

              * tftpd

              ** Add LOG_NDELAY to openlog().  The file descriptor for logging must
              ** be active before chrooting happens.

              * Improved documentation, self-tests and build environment.

              * Noteworthy changes in release 1.9.4 (2015-06-09) [stable]

              ** Earlier release
              """),
        .init(formula: .inetutils, version: "1.9.4", date: "June 9, 2015",
              items: ["This is a minor bug release that fixes a regression in `ifconfig'."], text: """
              June 9, 2015
              Version 1.9.4:

              This is a minor bug release that fixes a regression in `ifconfig'.
              \u{000C}
              May 12, 2015
              Version 1.9.3:

              Earlier release.
              """),
        .init(formula: .inetutils, version: "1.9.1", date: "January 6, 2012",
              items: ["Don't install git-merge-changelog."], text: """
              January 6, 2012
              Version 1.9.1:

              * Don't install git-merge-changelog.
              """),
        .init(formula: .inetutils, version: "1.8", date: "May 15, 2010",
              items: ["ifconfig: To obtain a list of the available built-in output formats, use ifconfig --format=help",
                      "There is now a man page for ping6 too."], text: """
              May 15, 2010
              Version 1.8:

              * ifconfig

              To obtain a list of the available built-in output formats, use

                       ifconfig --format=help

              * There is now a man page for ping6 too.
              """),
        .init(formula: .potrace, version: "1.16", date: "September 17, 2019",
              items: ["Tighten tests and normalize rotation angles.", "Improve build portability."], text: """
              October 1, 2020: Release 1.160

               Later release

              September 17, 2019: Release 1.16

               Tighten tests and normalize
               rotation angles.

               Improve build portability.

              August 5, 2017: Release 1.15

               Earlier release
              """),
        .init(formula: .automake, version: "1.20", date: "2026-11-07",
              items: ["Allow tools to use the pipe jobserver. Dry-run behavior remains the same.",
                      "Handle dangling symbolic links."],
              content: [.heading("New features added"),
                        .note("Allow tools to use the pipe jobserver. Dry-run behavior remains the same."),
                        .heading("Bugs fixed"),
                        .note("Handle dangling symbolic links.")], text: """
              ~~~~~~~~~~~~~~~~~~~~
              New in 1.20.1 (2026-12-15):

              * Bugs fixed

                - Later release

              ~~~~~~~~~~~~~~~~~~~~
              New in 1.20 (2026-11-07):

              * New features added

                - Allow tools to use
                  the pipe jobserver.

                  Dry-run behavior remains the same.

              * Bugs fixed

                - Handle dangling symbolic links.

              ~~~~~~~~~~~~~~~~~~~~
              New in 1.19:

              * New features added

                - Earlier release
              """),
        .init(formula: .poppler, version: "26.11.0", date: nil,
              items: ["Fix subsetting for multiline annotations.", "Expose RichMedia assets."],
              content: [.heading("core"),
                        .note("Fix subsetting for multiline annotations."),
                        .heading("qt6"),
                        .note("Expose RichMedia assets.")], text: """
              Release 26.11.01:
                      core:
                       * Later release

              Release 26.11.0:
                      core:
                       * Fix subsetting for
                         multiline annotations.

                      qt6:
                       * Expose RichMedia assets.

              Release 26.10.0:
                      core:
                       * Earlier release
              """),
        .init(formula: .iperf, version: "2.2.1", date: "Oct 26th, 2024",
              items: ["Support enhanced UDP sum reports when -P is greater than one.",
                      "Update the manual."], text: """
              2.2.10 (as of November 13th, 2026)
              ------------------------------
              o Later release

              2.2.1 (as of Oct 26th, 2024)
              ------------------------------
              o Support enhanced UDP sum reports
                when -P is greater than one.
              o Update the manual.

              2.2.0 (as of April 9th, 2024)
              ------------------------------
              o Earlier release
              """),
        .init(formula: .iperf, version: "2.2.2", date: "November 11th, 2026",
              items: ["Fix reporting with full duplex."], text: """
              2.2.2 (release, November 11th, 2026)
              ------------------------------
              o Fix reporting with full duplex.

              2.2.2 (as of September 29th, 2026)
              ------------------------------
              o Release candidate note.

              2.2.1 (as of Oct 26th, 2024)
              ------------------------------
              o Earlier release
              """)
    ]

    @Test(arguments: samples)
    func extractsExactVersion(_ sample: Sample) throws {
        let document = try #require(sample.formula.document(version: sample.version))
        for source in [sample.text, sample.text.replacingOccurrences(of: "\n", with: "\r\n")] {
            let changelog = try #require(document.parse(source))
            let entry = try #require(changelog.entries.first)
            #expect(changelog.entries.count == 1)
            #expect(entry.version == sample.version)
            #expect(entry.date == sample.date)
            #expect(entry.items == sample.items)
            #expect(entry.content == sample.content)
        }
        let missing = try #require(sample.formula.document(version: "9.9.9"))
        #expect(missing.parse(sample.text) == nil)
    }

    @Test func indentedGlibItemKeepsItsTrailingColon() throws {
        let document = try #require(BrewCLIChangelog.glib.document(version: "2.90.2"))
        let notes = document.parse("""
            Overview of changes in GLib 2.90.2
            ==================================

            * Bugs fixed:
              - Preserve a trailing colon:
              - Another issue
            """)
        #expect(notes?.entries.first?.items == ["Preserve a trailing colon:", "Another issue"])
    }

    @Test func usesOfficialFilesAndBrowserPages() throws {
        let svg = try #require(BrewCLIChangelog.librsvg.document(version: "2.63.4"))
        #expect(svg.source.absoluteString == "https://download.gnome.org/sources/librsvg/2.63/librsvg-2.63.4.news")

        let priorPango = try #require(BrewCLIChangelog.pango.document(version: "1.58.1"))
        #expect(priorPango.source.absoluteString == "https://download.gnome.org/sources/pango/1.58/pango-1.58.2.news")

        let wget = try #require(BrewCLIChangelog.wget.document(version: "1.25.0"))
        #expect(wget.source.absoluteString == "https://cgit.git.savannah.gnu.org/cgit/wget.git/plain/NEWS?h=v1.25.0")
        #expect(wget.page.path == "/cgit/wget.git/tree/NEWS")

        let potrace = try #require(BrewCLIChangelog.potrace.document(version: "1.16"))
        #expect(potrace.source.absoluteString == "https://potrace.sourceforge.net/NEWS")

        let automake = try #require(BrewCLIChangelog.automake.document(version: "1.20"))
        #expect(automake.source.absoluteString == "https://cgit.git.savannah.gnu.org/cgit/automake.git/plain/NEWS?h=v1.20")
        #expect(automake.page.path == "/cgit/automake.git/tree/NEWS")

        let poppler = try #require(BrewCLIChangelog.poppler.document(version: "26.11.0"))
        #expect(poppler.source.absoluteString == "https://gitlab.freedesktop.org/poppler/poppler/-/raw/poppler-26.11.0/NEWS")
        #expect(poppler.page.path == "/poppler/poppler/-/blob/poppler-26.11.0/NEWS")

        let iperf = try #require(BrewCLIChangelog.iperf.document(version: "2.2.1"))
        #expect(iperf.source.host == "sourceforge.net")
        #expect(iperf.source.path == "/p/iperf2/code/ci/5fe98129177e1a9a5b3313ecda88b1a8a308b05e/tree/doc/RELEASE_NOTES")
        #expect(iperf.source.query == "format=raw")
        #expect(iperf.page.query == nil)

        let oldIperf = try #require(BrewCLIChangelog.iperf.document(version: "2.2.0"))
        let taggedIperf = try #require(BrewCLIChangelog.iperf.document(version: "2.2.2"))
        #expect(oldIperf.source.path == "/p/iperf2/code/ci/2-2-0/tree/doc/RELEASE_NOTES")
        #expect(taggedIperf.source.path == "/p/iperf2/code/ci/2.2.2/tree/doc/RELEASE_NOTES")
    }

    @Test(arguments: [("2.8", "NEWS.md", "v2.8"), ("2.7", "NEWS.md", "v2.7"),
                      ("2.6", "NEWS", "v2.6"), ("1.9.4", "NEWS", "inetutils-1_9_4")])
    func inetutilsUsesTaggedNEWS(version: String, file: String, tag: String) throws {
        let document = try #require(BrewCLIChangelog.inetutils.document(version: version))
        let root = "https://cgit.git.savannah.gnu.org/cgit/inetutils.git"
        #expect(document.source.absoluteString == root + "/plain/" + file + "?h=" + tag)
        #expect(document.page.absoluteString == root + "/tree/" + file + "?h=" + tag)
    }
}
