import Foundation
import Testing
@testable import DuoUpdaterCore

struct GraffNanoReleaseTests {
    @Test func readsEmbeddedVersionsWithoutRunningTheExecutable() {
        let arm64 = Data([0xcf, 0xfa, 0xed, 0xfe, 0x0c, 0, 0, 1])
        let graff = arm64 + Data("\0simple-harness/0.302.74.99\0.kimi".utf8)
        let beta = arm64 + Data("\0simple-harness/0.302.74.100-beta.267.1\0.kimi".utf8)
        let nano = arm64 + Data("\0--version\0-V\0nano 0.3.82\n\0batch".utf8)
        #expect(ZigReleaseCLIProvider.version(in: graff, tool: .graff) == "0.302.74.99")
        #expect(ZigReleaseCLIProvider.version(in: beta, tool: .graff) == "0.302.74.100-beta.267.1")
        let legacy = arm64 + Data("\0simple-harness/0.0.1\0(empty response".utf8)
        #expect(ZigReleaseCLIProvider.version(in: legacy, tool: .graff) == "0.0.1")
        #expect(ZigReleaseCLIProvider.version(in: nano, tool: .nano) == "0.3.82")
        #expect(ZigReleaseCLIProvider.version(in: graff, tool: .nano) == nil)
        #expect(ZigReleaseCLIProvider.version(in: graff + beta, tool: .graff) == nil)
    }

    @Test func graffKeepsStableAndBetaSeparate() async throws {
        let release = ZigRelease(tool: .graff, fetch: { url, _, _, _ in
            if url.lastPathComponent == "latest" {
                return Data(#"{"tag_name":"v0.302.74.99","draft":false,"prerelease":false,"assets":[{"name":"graff-aarch64-macos.tar.gz"}]}"#.utf8)
            }
            return Data(#"""
            [
              {"tag_name":"v0.302.74.98","draft":false,"prerelease":false,"assets":[{"name":"graff-aarch64-macos.tar.gz"}]},
              {"tag_name":"v0.302.74.100-beta.267.1","draft":false,"prerelease":true,"assets":[{"name":"graff-aarch64-macos.tar.gz"}]},
              {"tag_name":"v0.302.74.101","draft":false,"prerelease":false,"assets":[{"name":"graff-aarch64-macos.tar.gz"}]},
              {"tag_name":"v0.302.74.101-beta.268.1","draft":false,"prerelease":false,"assets":[{"name":"graff-aarch64-macos.tar.gz"}]}
            ]
            """#.utf8)
        })
        #expect(try await release.latest().version == "0.302.74.99")
        #expect(try await release.latest(channel: .beta).version == "0.302.74.100-beta.267.1")
    }

    @Test func graffStableFallsBackWithinTheVendorHead() async throws {
        let release = ZigRelease(tool: .graff, fetch: { url, _, _, _ in
            if url.lastPathComponent == "latest" {
                return Data(#"{"tag_name":"v0.302.74.99","draft":false,"prerelease":false,"assets":[]}"#.utf8)
            }
            return Data(#"""
            [
              {"tag_name":"v0.302.74.101","draft":false,"prerelease":false,"assets":[{"name":"graff-aarch64-macos.tar.gz"}]},
              {"tag_name":"v0.302.74.98","draft":false,"prerelease":false,"assets":[{"name":"graff-aarch64-macos.tar.gz"}]}
            ]
            """#.utf8)
        })
        #expect(try await release.latest().version == "0.302.74.98")
    }

    @Test func comparesBetaPagesAndFetchesNotesForTheSelectedTag() async throws {
        let beta = #"{"tag_name":"v0.302.74.90-beta.265.1","draft":false,"prerelease":true,"body":"- First page","assets":[{"name":"graff-aarch64-macos.tar.gz"}]}"#
        let latest = #"{"tag_name":"v0.302.74.100-beta.267.1","draft":false,"prerelease":true,"body":"- Later beta","assets":[{"name":"graff-aarch64-macos.tar.gz"}]}"#
        let release = ZigRelease(tool: .graff, fetch: { url, _, _, _ in
            switch url.query {
            case "per_page=100&page=1":
                return Data(("[" + Array(repeating: beta, count: 100).joined(separator: ",") + "]").utf8)
            case "per_page=100&page=2":
                return Data(("[" + latest + "]").utf8)
            case "per_page=30":
                return Data(("[" + beta + "]").utf8)
            default:
                #expect(url.path.hasSuffix("/tags/v0.302.74.100-beta.267.1"))
                return Data(latest.utf8)
            }
        })
        let update = try await release.latest(channel: .beta)
        #expect(update.version == "0.302.74.100-beta.267.1")
        let notes = try await release.notes(channel: .beta, version: update.version, force: false)
        #expect(notes.entries.first?.version == update.version)
    }

    @Test func nanoRequiresTheMacArtifact() async throws {
        let release = ZigRelease(tool: .nano, fetch: { url, _, _, _ in
            #expect(url.lastPathComponent == "releases")
            return Data(#"""
            [
              {"tag_name":"v0.3.83","draft":false,"prerelease":false,"body":"- iOS SDK updates","assets":[]},
              {"tag_name":"v0.3.82","draft":false,"prerelease":false,"body":"- Word timestamps","assets":[{"name":"nano-aarch64-macos.tar.gz","digest":"sha256:538f432e99fbd6326f91dc5385e8c423892168e7ce7e716f96c726875fe3d4a8"}]},
              {"tag_name":"v0.3.84","draft":false,"prerelease":false,"body":"- Flint updates","assets":[{"name":"flint-aarch64-macos.tar.gz"}]}
            ]
            """#.utf8)
        })
        let latest = try await release.latest()
        #expect(latest.version == "0.3.82")
        #expect(latest.hasArchive)
        let notes = try await release.notes(force: false)
        #expect(notes.entries.map(\.version) == ["0.3.82"])
    }
}
