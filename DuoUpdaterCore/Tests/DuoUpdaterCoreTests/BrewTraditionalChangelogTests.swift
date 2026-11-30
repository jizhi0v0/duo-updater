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

    // Use adjacent releases with the same numeric prefix to exercise both
    // matching the requested header and stopping at the next release.
    static let samples: [Sample] = [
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

    @Test func usesOfficialFilesAndBrowserPages() throws {
        let svg = try #require(BrewCLIChangelog.librsvg.document(version: "2.63.4"))
        #expect(svg.source.absoluteString == "https://download.gnome.org/sources/librsvg/2.63/librsvg-2.63.4.news")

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
}
