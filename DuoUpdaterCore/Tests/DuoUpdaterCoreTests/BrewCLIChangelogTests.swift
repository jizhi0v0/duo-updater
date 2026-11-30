import Foundation
import Testing
@testable import DuoUpdaterCore

struct BrewCLIChangelogTests {
    struct Sample: Sendable {
        let package: BrewCLIChangelog
        let version: String
        let date: String?
        let items: [String]
        let document: String
    }

    // Slices of the official release documents. Adjacent sections exercise
    // the version boundary, including the nested and unclosed HTML lists.
    static let samples: [Sample] = [
        .init(package: .curl, version: "8.23.0", date: "October 14 2026",
              items: ["SMB: drop support", "base64: optimize decode lookup table"], document: """
              <h1> Changes in 8.23.0 - October 14 2026 </h1>
              <p> Changes:
              <ul class="changes"><li> <a href="https://curl.se/bug/?i=22652">SMB: drop support</a></ul>
              <p> Bugfixes:
              <ul class="bugfixes"><li>base64: optimize decode lookup table</ul>
              <h2> Further </h2><ul><li>Older releases</ul>
              """),
        .init(package: .go, version: "1.27.4", date: "2026-11-10",
              items: ["includes security fixes to cgo and the go command."], document: """
              <p id="go1.27.3">go1.27.3 (released 2026-10-19) includes security fixes to x509.</p>
              <p id="go1.27.4">
              go1.27.4
              (released 2026-11-10)
              includes security fixes to cgo and the <code>go</code> command.
              </p>
              """),
        .init(package: .go, version: "1.27.0", date: nil,
              items: ["Go 1.27 now supports generic methods."], document: """
              <article class="Doc Article">
              <h1>Go 1.27 Release Notes</h1>
              <h2 id="language">Changes to the language</h2>
              <p>Go 1.27 now supports <a href="/issue/77273">generic methods</a>.</p>
              </article><p>Footer</p>
              """),
        .init(package: .exiftool, version: "13.55", date: "Apr. 7, 2026",
              items: ["Added a few new Windows LNK GUID values", "Extract more unknown information from QuickTime metadata tracks"],
              document: """
              <a name='v13.55'><b>Apr. 7, 2026 - Version 13.55</b></a> <span class=grn>(production release)</span>
              <ul>
              <li>Added a few new Windows LNK GUID values
              <li>Extract more unknown information from QuickTime metadata tracks
              </ul>
              <a name='v13.54'><b>Apr. 1, 2026 - Version 13.54</b></a>
              <ul><li>Older release</ul>
              """),
        .init(package: .nmap, version: "7.993", date: "2026-10-23",
              items: ["[NSE]Fixed a regression which prevented scripts in the version category from running.",
                      "[Ncat]Updated Ncat's ca-bundle.crt."], document: """
              <a href="#7.993">Nmap 7.993 [2026-10-23]</a>
              <h3 class="nmap-version">Nmap 7.993 [2026-10-23] <a id="7.993">&#167;</a></h3><ul class="changes">
              <li><span class="cltag">[NSE]</span>Fixed a regression which prevented scripts in the version
              category from running.
              <li><span class="cltag">[Ncat]</span>Updated Ncat&#39;s ca-bundle.crt.
              </ul><h3 class="nmap-version">Nmap 7.992 [2026-10-15]</h3><ul><li>Older release</ul>
              """),
        .init(package: .androidPlatformTools, version: "37.0.1", date: "July 2026",
              items: ["Add trace level.", "Improve USB hotplug system.", "Disable libusb."], document: """
              <h4 id="3701_july_2026" data-text="37.0.1 (July 2026)" tabindex="-1">37.0.1 (July 2026)</h4>
              <p><strong>adb</strong></p>
              <ul><li>Add trace level.</li><li><p><strong>Linux:</strong></p>
              <ul><li>Improve USB hotplug system.</li></ul></li>
              <li><p><strong>MacOS:</strong></p><ul><li>Disable <code>libusb</code>.</li></ul></li></ul>
              <h4 id="3700_feb_2026">37.0.0 (Feb 2026)</h4><ul><li>Prior release</li></ul>
              """),
        .init(package: .mitmproxy, version: "12.3.1", date: "25 October 2026",
              items: ["mitmproxy now supports Python 3.15. Binary releases ship with 3.15 by default."], document: """
              ## Unreleased: mitmproxy next

              - Work in progress

              ## 25 October 2026: mitmproxy 12.3.1

              - mitmproxy now supports Python 3.15. Binary releases ship with 3.15 by default.

              ## 22 October 2026: mitmproxy 12.3.0

              - Older release
              """),
        .init(package: .mtr, version: "0.96", date: nil,
              items: ["Change UDP and ICMP sockets binding to accept a source IP from the -a CLI option"], document: """
              V0.96
                 23hiro (1):
                       Merge branch 'traviscross:master' into master

                 Alarig Le Lay (1):
                       Change UDP and ICMP sockets binding to accept a source IP from the -a CLI option
              V0.95
                       Older release
              """),
        .init(package: .upx, version: "5.3.1", date: "26 Nov 2026",
              items: ["bug fixes - see https://github.com/upx/upx/milestone/26"], document: """
              Changes in 5.3.1 (26 Nov 2026):
                * bug fixes - see https://github.com/upx/upx/milestone/26

              Changes in 5.3.0 (28 Oct 2026):
                * new format win64/arm64
              """),
        .init(package: .upx, version: "5.0.0", date: "20 Feb 2025",
              items: ["ELF: PT_MIPS_ABIFLAGS is now forwarded into the compressed output; qemu-mips can choose the right floating-point emulation",
                      "ELF: many minor internal changes fix nits revealed by fuzzing"], document: """
              Changes in 5.0.0 (20 Feb 2025):
                * ELF: PT_MIPS_ABIFLAGS is now forwarded into the compressed output;
                  qemu-mips can choose the right floating-point emulation
                * ELF: many minor internal changes fix nits revealed by fuzzing
              """),
    ]

    @Test(arguments: samples)
    func extractsOnlyTheRequestedRelease(_ sample: Sample) throws {
        let recipe = try #require(sample.package.document(version: sample.version))
        let log = try #require(recipe.parse(sample.document))
        #expect(log.entries.count == 1)
        let entry = try #require(log.entries.first)
        #expect(entry.version == sample.version)
        #expect(entry.date == sample.date)
        #expect(entry.items == sample.items)
        let missing = try #require(sample.package.document(version: "20.20.20"))
        #expect(missing.parse(sample.document) == nil)
    }

    @Test func routesOnlyTheSupportedCasks() {
        #expect(BrewFormulaReleaseService.hasCaskNotes(for: "android-platform-tools"))
        #expect(BrewFormulaReleaseService.hasCaskNotes(for: "mitmproxy"))
        #expect(!BrewFormulaReleaseService.hasCaskNotes(for: "curl"))
        #expect(!BrewFormulaReleaseService.hasCaskNotes(for: "other/tap/mitmproxy"))
        #expect(BrewFormulaReleaseService.hasDedicatedNotes(for: "go@1.26"))
        #expect(!BrewFormulaReleaseService.hasDedicatedNotes(for: "other/tap/go@1.26"))
        #expect(BrewFormulaReleaseService.linksToOfficialNotes(for: "upx"))
        #expect(BrewFormulaReleaseService.linksToOfficialNotes(for: "gradle"))
        #expect(!BrewFormulaReleaseService.linksToOfficialNotes(for: "azure-cli"))
    }

    @Test func keepsAdbAndFastbootHeadingsInOlderDocuments() throws {
        let document = try #require(BrewCLIChangelog.androidPlatformTools.document(version: "35.0.0"))
        let log = try #require(document.parse("""
        <h4 id="3500_february_2024">35.0.0 (February 2024)</h4>
        <ul>
        <li><strong>adb</strong><ul><li>Fix adb startup on hosts without USB.</li></ul></li>
        <li><strong>fastboot</strong><ul><li>Limit the maximum size of the incoming packet queue.</li></ul></li>
        </ul>
        <h4 id="3405_october_2023">34.0.5 (October 2023)</h4>
        """))
        #expect(log.entries.first?.content == [
            .heading("adb"), .note("Fix adb startup on hosts without USB."),
            .heading("fastboot"), .note("Limit the maximum size of the incoming packet queue."),
        ])
    }
}
