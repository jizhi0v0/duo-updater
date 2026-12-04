import Foundation
import Testing

@testable import DuoUpdaterCore

/// FlyEnv writes its release bodies as a formatted notes document — a title, then
/// `## **🚀 New Features**` / `## **🛠️ Improvements & Bug Fixes**`, then numbered
/// `### **1. <title>**` subsections. This is the head of the real `v4.20.2` body,
/// cut after the second subsection's bullets.
@Suite struct FlyEnvChangelogTests {

    private func recipe() throws -> ChangelogRecipe {
        try #require(ChangelogRecipeRegistry.recipes.first {
            $0.bundleID == "phpstudy.xpfme.com"
        })
    }

    @Test func readsTheReleaseBodiesAsStructuredMarkdown() throws {
        let r = try recipe()
        #expect(r.structuredFormat == .flyEnvReleases)
        #expect(r.source.absoluteString.contains("xpf0000/FlyEnv"))
    }

    /// The document's own title never becomes a change line, and each `- **…**`
    /// bullet under the numbered subsections does. Mutation: parse without the
    /// markdown parser (a `- `-only regex) → the count and the first item fail.
    @Test func theNotesDocumentBecomesItsBullets() throws {
        let body = """
        # **FlyEnv v4.20.2 Update Release Notes**

        ## **🚀 New Features**

        ### **1. Added Windows Project Environment Support for Git Bash**

        FlyEnv's Windows shell initialization now integrates with **Git Bash**, allowing configured projects to use their selected runtime paths automatically in the terminal.

        This integration provides:

        - **Automatic Project PATH Loading**: Load runtime paths from a configured project's `.flyenv` file when opening Git Bash in that directory or navigating into it
        - **Environment Switching**: Remove the previous project's injected paths when switching projects or leaving a configured directory
        - **Shell Profile Integration**: Configure interactive and login shells while preserving existing profile content and prompt handlers
        - **Setup Feedback**: Report Git Bash setup problems while allowing PowerShell initialization to complete

        Run **Shell Initialization** in FlyEnv and open a new Git Bash session to activate the integration.

        ### **2. Added a Windows PHP Extension Installer**

        The PHP Extensions page now includes an **Install extensions** view for the selected Windows PHP version.

        - **Extension Search and Status**: Search online packages alongside locally configured extensions, with loaded, not loaded, and not configured states
        - **Build Matching**: Select compatible binaries from PHP's official Windows extension archive by PHP version, thread safety, compiler, and architecture
        - **Installation Progress and Backups**: View installer output, retain the operation result for each PHP version, and locate the `php.ini` backup
        - **Configuration Controls**: Repair configured extensions that are not loading or disable supported entries in the selected `php.ini`
        """
        let entry = try #require(GitHubMarkdownParser.parse(
            body: body, version: "4.20.2", date: nil)?.entries.first)
        #expect(entry.items.count == 8)
        #expect(entry.items.first?.hasPrefix("**Automatic Project PATH Loading**") == true)
        #expect(!entry.items.contains { $0.contains("Update Release Notes") })
        #expect(!entry.items.contains { $0.contains("This integration provides") })
    }
    @Test func keepsLongProseNotesBesideOlderBulletReleases() throws {
        let body = """
        # **FlyEnv v4.21.1 Update Release Notes**

        ## **🚀 New Features**

        ### **1. Added NTP Server Plugin**

        Run a local NTP server on Windows, macOS, or Linux to test how applications and devices behave at a particular time.

        Install a server version through **Version Manager**.

        ## **🛠️ Improvements & Bug Fixes**

        ### **3. Fixed Podman Lists and Remote Machine Connections**

        Podman now displays containers whose port data is returned as null.
        """
        let longBody = body + (1...13).map { "\n\nAdditional implementation detail \($0) for server testing." }.joined()
        #expect(GitHubMarkdownParser.parse(body: longBody, version: "4.21.1", date: nil) == nil)

        let releases: [[String: Any]] = [
            ["tag_name": "v4.21.1", "prerelease": false, "draft": false, "body": longBody],
            ["tag_name": "v4.21.0", "prerelease": false, "draft": false, "body": "- Global and Project Memories"],
        ]
        let json = String(decoding: try JSONSerialization.data(withJSONObject: releases), as: UTF8.self)
        let notes = try #require(ChangelogService.parse(try recipe(), body: json))
        #expect(notes.entries.map(\.version) == ["4.21.1", "4.21.0"])
        let markdown = try #require(notes.entries.first?.markdown)
        #expect(markdown.contains("### **1. Added NTP Server Plugin**"))
        #expect(markdown.contains("Additional implementation detail 13"))
        #expect(!markdown.contains("FlyEnv v4.21.1 Update Release Notes"))
        #expect(notes.entries.last?.items == ["Global and Project Memories"])
        #expect(notes.entries.last?.markdown == nil)
    }

}
