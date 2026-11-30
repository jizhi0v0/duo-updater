import Foundation
import Testing
@testable import DuoUpdaterCore

struct BrewOpenJDKChangelogTests {
    @Test(arguments: ["17.0.21.1", "21.0.13.1"])
    func extractsFixesFromExactBackportsMonitorReport(_ version: String) throws {
        let document = try #require(BrewCLIChangelog.openJDK.document(version: version))
        let archive = "https://builds.shipilev.net/backports-monitor/"
        #expect(document.source.absoluteString == archive + "release-notes-\(version).txt")
        #expect(document.page.absoluteString == archive + "release-notes-\(version).html")

        let text = """
        RELEASE NOTES FOR: \(version)
        ==========================================================================

        Notes generated: Sun Nov 29 06:09:18 CET 2026

        Hint: Prefix bug IDs with https://bugs.openjdk.org/browse/ to reach the relevant JIRA entry.

        JAVA ENHANCEMENT PROPOSALS (JEP):

          None.

        RELEASE NOTES:

          None.

        ALL FIXED ISSUES, BY COMPONENT AND PRIORITY:

        client-libs/2d:
          (P3) JDK-8394492: Refresh the FreeType dependency

        security-libs/org.ietf.jgss:krb5:
          (P4) JDK-8316771: Fill in missing Kerberos error messages

        CARRIED OVER FROM PREVIOUS RELEASES:

          (P4) JDK-123: A fix already present in the previous update
        """
        for report in [text, text.replacingOccurrences(of: "\n", with: "\r\n")] {
            let changelog = try #require(document.parse(report))
            let entry = try #require(changelog.entries.first)
            let freetype = "(P3) JDK-8394492: Refresh the FreeType dependency"
            let kerberos = "(P4) JDK-8316771: Fill in missing Kerberos error messages"
            #expect(changelog.entries.count == 1)
            #expect(entry.version == version)
            #expect(entry.date == nil)
            #expect(entry.items == [freetype, kerberos])
            #expect(entry.content == [
                .heading("ALL FIXED ISSUES, BY COMPONENT AND PRIORITY"),
                .heading("client-libs/2d"), .note(freetype),
                .heading("security-libs/org.ietf.jgss:krb5"), .note(kerberos)
            ])
        }
    }

    @Test func retainsAuthoredNotesAndJEPDescriptions() throws {
        let document = try #require(BrewCLIChangelog.openJDK.document(version: "21.0.13"))
        let text = """
        RELEASE NOTES FOR: 21.0.13
        ==========================================================================

        JAVA ENHANCEMENT PROPOSALS (JEP):

          JEP 101: Improve change reporting

              Guide readers to the behaviors that
              changed in this update.

        RELEASE NOTES:

        core-libs/java.time:

            JDK-123: Time-zone database update

              The new data is available via `ZoneRulesProvider`.

              See the [IANA release
              page](https://www.iana.org/time-zones) &amp; the <Region> format.

        ALL FIXED ISSUES, BY COMPONENT AND PRIORITY:

        core-libs/java.time:
          (P3) JDK-456: Correct parsing for an offset

        RELEASE NOTES FOR: 21.0.12
        ==========================================================================
        core-libs/java.time:
          (P3) JDK-789: An earlier fix
        """
        let changelog = try #require(document.parse(text))
        let entry = try #require(changelog.entries.first)
        let proposal = "JEP 101: Improve change reporting Guide readers to the behaviors that changed in this update."
        let authored = "JDK-123: Time-zone database update The new data is available via ZoneRulesProvider. See the IANA release page & the <Region> format."
        let fix = "(P3) JDK-456: Correct parsing for an offset"
        #expect(entry.items == [proposal, authored, fix])
        #expect(entry.content == [
            .heading("JAVA ENHANCEMENT PROPOSALS (JEP)"), .note(proposal),
            .heading("RELEASE NOTES"), .heading("core-libs/java.time"), .note(authored),
            .heading("ALL FIXED ISSUES, BY COMPONENT AND PRIORITY"), .heading("core-libs/java.time"), .note(fix)
        ])
    }

    @Test func rejectsWrongVersionAndReportsWithoutNotes() throws {
        let document = try #require(BrewCLIChangelog.openJDK.document(version: "17.0.21.1"))
        let wrongVersion = """
        RELEASE NOTES FOR: 17.0.21.10
        ==========================================================================

        ALL FIXED ISSUES, BY COMPONENT AND PRIORITY:

        core-libs:
          (P4) JDK-123: This issue is fixed in another version
        """
        #expect(document.parse(wrongVersion) == nil)
        let empty = """
        RELEASE NOTES FOR: 17.0.21.1
        ==========================================================================

        JAVA ENHANCEMENT PROPOSALS (JEP):

          None.

        RELEASE NOTES:

          None.

        ALL FIXED ISSUES, BY COMPONENT AND PRIORITY:
        """
        #expect(document.parse(empty) == nil)
        #expect(document.parse("<html>RELEASE NOTES FOR: 17.0.21.1</html>") == nil)
    }
}
