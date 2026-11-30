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
        .init(package: .bun, version: "1.4.4", date: "22 Oct 2026",
              items: ["Bun fmt & faster shell startup."], document: """
              <item>
                <title>Bun v1.4.4</title>
                <link>https://bun.com/blog/bun-v1.4.4</link>
                <guid>https://bun.com/blog/bun-v1.4.4</guid>
                <description>Bun fmt &amp; faster shell startup.</description>
                <pubDate>Thu, 22 Oct 2026 00:58:24 GMT</pubDate>
              </item>
              <item>
                <title>Bun v1.4.3</title>
                <link>https://bun.com/blog/bun-v1.4.3</link>
                <guid>https://bun.com/blog/bun-v1.4.3</guid>
                <description>Bun check.</description>
                <pubDate>Sat, 10 Oct 2026 03:18:05 GMT</pubDate>
              </item>
              """),
        .init(package: .bun, version: "1.4.0", date: "20 Aug 2026",
              items: ["Bun 1.4 adds Bun.Image."], document: """
              <item>
                <title>Bun 1.4</title>
                <link>https://bun.com/blog/bun-v1.4</link>
                <guid>https://bun.com/blog/bun-v1.4</guid>
                <description>Bun 1.4 adds Bun.Image.</description>
                <pubDate>Thu, 20 Aug 2026 00:53:44 GMT</pubDate>
              </item>
              """),
        .init(package: .ffmpeg, version: "9.1", date: nil,
              items: ["ASTC image encoding and decoding", "extensively improved AAC encoder"], document: """
              version <next>:
              - Unreleased feature

              version 9.1:
              - ASTC image encoding
                and decoding
              - extensively improved AAC encoder

              version 9.0:
              - Earlier release
              """),
        .init(package: .ffmpeg, version: "9.0.1", date: nil,
              items: ["avcodec/lcldec: clear unused chunks", "avformat/mlv: close the packet"], document: """
              version 9.0.1:
               Bump for 9.0.1
               avcodec/lcldec: clear unused chunks
               Update for 9.0.1
               avformat/mlv: close the packet

              version 9.0:
              - Earlier release
              """),
        .init(package: .ffmpeg, version: "2.8.22", date: nil,
              items: ["avformat/rtsp: Use rtsp_st->stream_index"], document: """
              2.8.22:
               avformat/rtsp: Use rtsp_st->stream_index
               Update for FFmpeg 2.8.22

              2.8.21:
               Note from an earlier release
              """),
        .init(package: .tmux, version: "3.8", date: nil,
              items: ["Many improvements to floating panes:",
                      "new-pane and split-window can now set the title with -T.",
                      "Layout strings now use a JSON subset format. The old format is still accepted."], document: """
              CHANGES FROM 3.7c TO 3.8

              * Many improvements to floating panes:

                - new-pane and split-window can now set
                  the title with -T.

              * Layout strings now use a JSON subset format.
                The old format is still accepted.

              CHANGES FROM 3.7b TO 3.7c

              * Earlier release
              """),
        .init(package: .tmux, version: "3.7c", date: nil,
              items: ["Fix scrollbar initial state so they appear on new windows."], document: """
              CHANGES FROM 3.7b TO 3.7c

              * Fix scrollbar initial state so they appear on new windows.

              CHANGES FROM 3.7a TO 3.7b

              * Earlier release
              """),
        .init(package: .tmux, version: "3.1c", date: nil,
              items: ["Fix a stack overflow on colon-separated CSI parsing."], document: """
              CHANGED FROM 3.1b TO 3.1c

              * Fix a stack overflow on colon-separated CSI parsing.

              CHANGES FROM 3.1a TO 3.1b

              * Earlier release
              """),
        .init(package: .tmux, version: "2.6", date: "05 October 2017",
              items: ["Add select-pane -T to set pane title."], document: """
              CHANGES FROM 2.5 TO 2.6, 05 October 2017

              * Add select-pane -T to set pane title.

              CHANGES FROM 2.4 to 2.5 09 May 2017

              * Earlier release
              """),
        .init(package: .socat, version: "1.8.1.3", date: nil,
              items: ["Fixed a false positive in the shell test."], document: """
              <pre><code id="sourcecode" class="no-highlight"><span id="line1">
              </span><span id="line2">####################### V 1.8.1.3:
              </span><span id="line3">
              </span><span id="line4">Testing:
              </span><span id="line5">\tFixed a false positive in
              </span><span id="line6">\tthe shell test.
              </span><span id="line7">
              </span><span id="line8">####################### V 1.8.1.2:
              </span><span id="line9">\tSome other fix.
              </span></code></pre>
              """),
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

    @Test func routesBunForTheCoreFormulaAndOfficialTap() throws {
        for name in ["bun", "oven-sh/bun/bun"] {
            #expect(BrewFormulaReleaseService.hasDedicatedNotes(for: name))
            #expect(BrewFormulaReleaseService.linksToOfficialNotes(for: name))
            #expect(!BrewFormulaReleaseService.hasCaskNotes(for: name))
        }
        #expect(!BrewFormulaReleaseService.hasDedicatedNotes(for: "other/tap/bun"))
        let document = try #require(BrewCLIChangelog.bun.document(version: "1.4.0"))
        #expect(document.source.absoluteString == "https://bun.com/rss.xml")
        #expect(document.page.absoluteString == "https://bun.com/blog/bun-v1.4")
        #expect(document.missingNotesPage?.absoluteString == "https://github.com/oven-sh/bun/releases/tag/bun-v1.4.0")
        let oldDocument = try #require(BrewCLIChangelog.bun.document(version: "0.5.0"))
        #expect(oldDocument.page.absoluteString == "https://bun.com/blog/bun-v0.5.0")
        let oldEntry = oldDocument.parse("""
        <item>
          <title>Bun v0.5</title>
          <link>https://bun.com/blog/bun-v0.5.0</link>
          <guid>https://bun.com/blog/bun-v0.5.0</guid>
          <description>Improved compatibility.</description>
          <pubDate>Thu, 12 Jan 2023 00:00:00 GMT</pubDate>
        </item>
        """)?.entries.first
        #expect(oldEntry?.version == "0.5.0")
    }

    @Test func derivesTaggedSourcesFromTheValidatedVersion() throws {
        #expect(BrewFormulaReleaseService.hasDedicatedNotes(for: "ffmpeg@8"))
        #expect(BrewFormulaReleaseService.hasDedicatedNotes(for: "ffmpeg@2.8"))
        #expect(!BrewFormulaReleaseService.hasDedicatedNotes(for: "other/tap/ffmpeg@8"))
        let ffmpeg = try #require(BrewCLIChangelog.ffmpeg.document(version: "9.0.2"))
        #expect(ffmpeg.source.absoluteString == "https://raw.githubusercontent.com/FFmpeg/FFmpeg/n9.0.2/Changelog")
        let tmux = try #require(BrewCLIChangelog.tmux.document(version: "3.7c"))
        #expect(tmux.source.absoluteString == "https://raw.githubusercontent.com/tmux/tmux/3.7c/CHANGES")
        #expect(BrewCLIChangelog.tmux.document(version: "3.7c/other") == nil)
        #expect(BrewCLIChangelog.ffmpeg.document(version: "9.0.2a") == nil)
    }

    @Test func parsesBunGitHubNoteWithoutTheReleaseTemplate() {
        let template = """
        To install:
        ```bash
        curl -fsSL https://bun.sh/install | bash
        # or you can use npm
        ```

        Windows:
        ```bash
        irm https://bun.sh/install.ps1 | iex
        ```

        To upgrade to Bun v1.1.35:
        ```bash
        bun upgrade
        ```

        ### [Read Bun v1.1.35's release notes on Bun's blog](https://bun.com/blog/bun-v1.1.35)

        ### Thanks to 1 contributor!

        - [@contributor](https://github.com/contributor)
        """
        let fix = "This release corrects a packaging issue that published the stable build as canary."
        let body = (fix + "\n\n" + template).replacingOccurrences(of: "\n", with: "\r\n")
        let log = GitHubMarkdownParser.parse(
            body: BrewCLIChangelog.bunGitHubNotesBody(body), version: "1.1.36",
            date: "2024-11-19", skipSections: ["Contributors"])
        #expect(log?.entries.first?.items == [fix])
        #expect(GitHubMarkdownParser.parse(
            body: BrewCLIChangelog.bunGitHubNotesBody(template), version: "1.1.36",
            date: nil, skipSections: ["Contributors"]) == nil)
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
