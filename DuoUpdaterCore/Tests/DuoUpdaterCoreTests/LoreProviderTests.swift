import Foundation
import Testing
@testable import DuoUpdaterCore

struct LoreProviderTests {
    @Test func terminalInstallerTargetsTheDirectoryInCLIOnlyMode() {
        let command = LoreProvider.terminalCommand(directory: "/fixture/it's a bin", version: "0.15.0")
        #expect(command?.display ==
            #"curl -fsSL https://raw.githubusercontent.com/EpicGames/lore/main/scripts/install.sh | LORE_DEMO=0 LORE_SERVER=0 bash -s -- --repo EpicGames/lore --version v0.15.0 --install-dir '/fixture/it'\''s a bin'"#)
    }

    @Test(arguments: ["/fixture/$literal/bin", "/fixture/bin:", "/fixture/new\nline"])
    func terminalInstallerIsWithheldForPathsTheVendorCannotWriteSafelyToAShellProfile(_ directory: String) {
        #expect(LoreProvider.terminalCommand(directory: directory, version: "0.15.0") == nil)
    }

    @Test func parsesPublishedVersionOutput() {
        #expect(LoreProvider.parseVersion("lore 0.8.3+201\n") == "0.8.3")
        #expect(LoreProvider.parseVersion("lore 0.14.0+2389\r\n") == "0.14.0")
        #expect(LoreProvider.parseVersion("loreserver 0.14.0+2389") == nil)
        #expect(LoreProvider.parseVersion("lore 0.14.0-rc.1+2389") == nil)
        #expect(LoreProvider.parseVersion("lore 0.14.0\n0.15.0") == nil)
    }

    @Test func choosesOnlyTheUniqueChecksummedArm64Client() throws {
        let digest = String(repeating: "a", count: 64)
        func asset(_ name: String, digest: String? = "sha256:" + String(repeating: "a", count: 64))
            -> LoreRelease.Published.Asset
        {
            .init(name: name, digest: digest)
        }
        let client = asset("lore-v0.14.0-aarch64-apple-darwin.tar.gz")
        let siblings = [
            asset("loreserver-v0.14.0-aarch64-apple-darwin.tar.gz"),
            asset("liblore-v0.14.0-aarch64-apple-darwin.tar.gz"),
            asset("lore-v0.14.0-aarch64-apple-darwin-debug.tar.gz"),
            asset("lore-v0.14.0-x86_64-unknown-linux-gnu.tar.gz"),
        ]
        func release(_ assets: [LoreRelease.Published.Asset]) -> LoreRelease.Published {
            .init(tag_name: "v0.14.0", draft: false, prerelease: false, assets: assets)
        }
        let archive = try #require(release(siblings + [client]).archive)
        #expect(archive.digest == digest)
        #expect(archive.url.absoluteString ==
            "https://github.com/EpicGames/lore/releases/download/v0.14.0/lore-v0.14.0-aarch64-apple-darwin.tar.gz")
        #expect(release(siblings).archive == nil)
        #expect(release([client, client]).archive == nil)
        #expect(release([asset(client.name, digest: nil)]).archive == nil)
    }

    @Test func rejectsAnotherTagForTheInstalledArchive() async {
        let release = LoreRelease { url, purpose, _, _ in
            #expect(url.path == "/repos/EpicGames/lore/releases/tags/v0.13.0")
            #expect(purpose == .install)
            return Data(#"{"tag_name":"v0.14.0","draft":false,"prerelease":false,"assets":[]}"#.utf8)
        }
        await #expect(throws: LoreRelease.Failure.invalidRelease) {
            try await release.tagged("0.13.0")
        }
    }

    @Test func rejectsATagDemotedToPrerelease() async {
        let release = LoreRelease { _, _, _, _ in
            Data(#"{"tag_name":"v0.14.0","draft":false,"prerelease":true,"assets":[]}"#.utf8)
        }
        await #expect(throws: LoreRelease.Failure.invalidRelease) {
            try await release.tagged("0.14.0")
        }
    }

    @Test func readsStructuredNotesForStableReleases() async throws {
        let release = LoreRelease { url, purpose, force, _ in
            #expect(url.query == "per_page=30")
            #expect(purpose == .changelog)
            #expect(force)
            return Data("""
                [
                  {"tag_name":"v0.15.0-rc.1","published_at":"2026-12-01T00:00:00Z","draft":false,"prerelease":true,"body":"- Preview"},
                  {"tag_name":"v0.14.0","published_at":"2026-11-17T00:00:00Z","draft":false,"prerelease":false,"body":"## Quick Install\\r\\n- Install boilerplate\\r\\n## Release Notes\\r\\n### Features\\r\\n- Linux virtual clones\\r\\n## Release Assets\\r\\n- Asset boilerplate"}
                ]
                """.utf8)
        }
        let notes = try await release.notes(force: true)
        #expect(notes.entries.map(\.version) == ["0.14.0"])
        #expect(notes.entries.first?.items == ["Linux virtual clones"])
    }
}
