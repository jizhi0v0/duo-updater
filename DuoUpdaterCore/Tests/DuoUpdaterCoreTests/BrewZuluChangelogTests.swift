import Foundation
import Testing
@testable import DuoUpdaterCore

@Suite struct BrewZuluChangelogTests {
    private static let html = """
    <div>November 17, 2026 - Revision 1.1</div>
    <h2 id="release-details">Release Details<a class="anchor" href="#release-details"></a></h2>
    <table class="tableblock">
    <tr><th>Azul Zulu Version</th><th>Update Type</th><th>JDK Version</th><th>Based on</th></tr>
    <tr><td>25.38.2010 (CA)</td><td>CSPU for <strong>PSU</strong></td><td>25.0.5.1+2</td><td>25.38.110</td></tr>
    <tr>
      <td><p>25.38.201 (CA) <br> 25.38.202 (SA)</p></td>
      <td><p>CSPU for <strong>PSU</strong></p></td><td><p>25.0.5.1+2</p></td>
      <td><p>25.38.110</p></td><td><p>25.0.5.0.3+1</p></td>
    </tr>
    <tr><td>21.54.201 (CA) <br> 21.54.202 (SA)</td><td>CSPU for PSU</td><td>21.0.13.1+2</td></tr>
    </table>
    <h2 id="fixed-issues">Fixed Issues</h2>
    <h3 id="fixed-common-vulnerabilities-and-exposures">Fixed CVEs</h3>
    <table id="myTable">
    <tr><td>1</td><td><a href="https://www.cve.org/CVERecord?id=CVE-2026-10000">CVE-2026-10000</a></td><td>25, 21</td><td>Compiler</td></tr>
    <tr><td>2</td><td>CVE-2026-10001</td><td>25, 21</td><td>JavaFX (libxml2)</td></tr>
    <tr><td>3</td><td>CVE-2026-10002</td><td>17</td><td>Libraries</td></tr>
    </table>
    <h3 id="non-cve-security-fixes">Non-CVE Security Fixes</h3>
    <table><tr><td>JDK-1001</td><td>25</td><td>Strengthen certificate checks</td><td>CPU,PSU</td></tr></table>
    <h3 id="openjdk-fixes-enhancements">OpenJDK Fixes and Enhancements</h3>
    <table>
    <tr><td>JDK-2001</td><td>21, 25, 27</td><td>Refresh the <code>tzdata</code> database</td><td>CPU,PSU</td></tr>
    <tr><td>JDK-2002</td><td>25</td><td>Update Libpng &amp; FreeType on macOS and Windows</td><td>PSU</td></tr>
    <tr><td>JDK-2003</td><td>21</td><td>Fix JDK 21 startup</td><td>PSU</td></tr>
    <tr><td>JDK-2004</td><td>125</td><td>Different major</td><td>PSU</td></tr>
    <tr><td>JDK-2005</td><td>25</td><td>Fix packaging on Windows</td><td>PSU</td></tr>
    </table>
    <h3 id="openjfx-fixes-enhancements">OpenJFX Fixes and Enhancements</h3>
    <table><tr><td>JDK-3001</td><td>25</td><td>Change media playback</td><td>PSU</td></tr></table>
    <h3 id="zulu-fixes-enhancements">Azul Zulu Fixes and Enhancements</h3>
    <table>
    <tr><td>ZULU-4001</td><td>25</td><td>Update PQJSSE</td><td>CPU,PSU</td></tr>
    <tr><td>ZULU-4002</td><td>25</td><td>Update JFX to zulu25.0.5.1+200</td><td>PSU</td></tr>
    <tr><td>ZULU-4003</td><td>25</td><td>32-bit builds fail after the FreeType update</td><td>PSU</td></tr>
    </table>
    <h3 id="zulufx-fixes-enhancements">Azul Zulu JavaFX Fixes</h3>
    <table><tr><td>ZULU-5001</td><td>25</td><td>Fix animation</td><td>PSU</td></tr></table>
    """

    @Test func selectsFixesForTheExactCommunityBuildAndJDKLine() throws {
        let version = "25.0.5.1,25.38.201"
        let document = try #require(BrewZuluChangelog.document(version: version))
        #expect(document.source.absoluteString == "https://docs.azul.com/core/release-notes")
        #expect(document.page.fragment == "fixed-issues")
        let entry = try #require(document.parse(Self.html)?.entries.first)
        #expect(entry.version == version)
        #expect(entry.date == "November 17, 2026")
        #expect(entry.content == [
            .heading("Security fixes"), .note("CVE-2026-10000 (Compiler)"),
            .note("Strengthen certificate checks (JDK-1001)"),
            .heading("OpenJDK fixes and enhancements"), .note("Refresh the tzdata database (JDK-2001)"),
            .note("Update Libpng & FreeType on macOS and Windows (JDK-2002)"),
            .heading("Azul Zulu fixes and enhancements"), .note("Update PQJSSE (ZULU-4001)"),
        ])
        let other = try #require(BrewZuluChangelog.document(version: "21.0.13.1,21.54.201"))
        #expect(other.parse(Self.html)?.entries.first?.items == [
            "CVE-2026-10000 (Compiler)", "Refresh the tzdata database (JDK-2001)", "Fix JDK 21 startup (JDK-2003)",
        ])
    }

    @Test func matchesTheBuildAndJDKTogetherInThePublishedCommunityColumn() throws {
        for version in ["25.0.5.0.3,25.38.110", "25.0.5.0.3,25.38.201", "25.0.5.1,25.38.202", "25.0.5.1,25.38.20"] {
            let document = try #require(BrewZuluChangelog.document(version: version))
            #expect(document.parse(Self.html) == nil)
            #expect(document.missingNotesPage?.absoluteString == "https://docs.azul.com/core/version-search")
            #expect(document.notFoundPage == document.missingNotesPage)
        }
        #expect(BrewZuluChangelog.document(version: "25.0.5.1") == nil)
        #expect(BrewZuluChangelog.document(version: "25.0.5.1,21.54.201") == nil)
        #expect(BrewZuluChangelog.document(version: "25.0.5.1,25.38.201/other") == nil)
    }

    @Test func cpuBuildsOnlyGetCpuFixes() throws {
        let document = try #require(BrewZuluChangelog.document(version: "25.0.5.1,25.38.201"))
        let cpu = Self.html.replacingOccurrences(of: "CSPU for <strong>PSU</strong>", with: "CSPU for <strong>CPU</strong>")
        let entry = try #require(document.parse(cpu)?.entries.first)
        #expect(entry.items == [
            "CVE-2026-10000 (Compiler)", "Strengthen certificate checks (JDK-1001)",
            "Refresh the tzdata database (JDK-2001)", "Update PQJSSE (ZULU-4001)",
        ])
        let unknown = cpu.replacingOccurrences(of: "CSPU for <strong>CPU</strong>", with: "Unknown update type")
        #expect(document.parse(unknown) == nil)
    }
}
