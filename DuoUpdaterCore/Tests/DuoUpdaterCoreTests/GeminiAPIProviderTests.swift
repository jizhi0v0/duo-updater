import Foundation
import Testing
@testable import DuoUpdaterCore

struct GeminiAPIProviderTests {
    @Test func readsTheReleaseVersionFromTheCorrectGoMainPackage() {
        let module = "github.com/google-gemini/gemini-api-cli"
        let main = GoBuildInfo.Module(path: module, version: "v0.4.6+dirty", replacement: nil)
        func build(_ package: String, flags: String) -> GoBuildInfo {
            GoBuildInfo(goVersion: "go1.26.9", packagePath: package, main: main,
                        dependencies: [], linkerFlags: flags)
        }

        let package = module + "/cmd/gemini-api"
        let flags = #""-s -w -X main.version=0.4.6 -X main.buildTime=2026-11-10T18:46:39Z""#
        #expect(GeminiAPIBinary.version(in: build(package, flags: flags)) == "0.4.6")
        #expect(GeminiAPIBinary.version(in: build("google-gemini/gemini-cli/cmd/gemini", flags: flags)) == nil)
        #expect(GeminiAPIBinary.version(in: build(package, flags: "-X main.version=0.5.0-rc.1")) == nil)
        #expect(GeminiAPIBinary.version(in: build(package, flags: "-X main.version=0.4.6 -X main.version=0.5.0")) == nil)
    }

    @Test func choosesOnlyTheUniqueVerifiedAssetForTheInstalledArchitecture() throws {
        let digest = String(repeating: "a", count: 64)
        let arm = GeminiAPIRelease.Published.Asset(name: "gemini-api_Darwin_arm64.tar.gz", digest: "sha256:" + digest)
        let intel = GeminiAPIRelease.Published.Asset(name: "gemini-api_Darwin_x86_64.tar.gz", digest: nil)
        let release = GeminiAPIRelease.Published(tag_name: "v0.5.0", draft: false, prerelease: false, assets: [arm, intel])
        let archive = try #require(release.archive(for: .arm64))
        #expect(archive.digest == digest)
        #expect(archive.url.absoluteString ==
            "https://github.com/google-gemini/gemini-api-cli/releases/download/v0.5.0/gemini-api_Darwin_arm64.tar.gz")
        #expect(release.archive(for: .x86_64) == nil)

        let ambiguous = GeminiAPIRelease.Published(tag_name: "v0.5.0", draft: false, prerelease: false,
                                                    assets: [arm, arm])
        #expect(ambiguous.archive(for: .arm64) == nil)
    }

    @Test func rejectsWrongTaggedRelease() async {
        let release = GeminiAPIRelease { url, purpose, _, _ in
            #expect(url.path == "/repos/google-gemini/gemini-api-cli/releases/tags/v0.4.6")
            #expect(purpose == .install)
            return Data(#"{"tag_name":"v0.5.0","draft":false,"prerelease":false,"assets":[]}"#.utf8)
        }
        await #expect(throws: GeminiAPIRelease.Failure.invalidRelease) {
            try await release.tagged("0.4.6")
        }
    }

    @Test func decodesStableReleaseNotesAndHonorsRefresh() async throws {
        let release = GeminiAPIRelease { url, purpose, force, _ in
            #expect(url.query == "per_page=30")
            #expect(purpose == .changelog)
            #expect(force)
            return Data("""
                [
                  {"tag_name":"v0.6.0-rc.1","published_at":"2026-12-01T00:00:00Z","draft":false,"prerelease":true,"body":"Preview"},
                  {"tag_name":"v0.5.0","published_at":"2026-11-20T00:00:00Z","draft":false,"prerelease":false,"body":"- New API commands"}
                ]
                """.utf8)
        }
        let notes = try await release.notes(force: true)
        #expect(notes.entries.map(\.version) == ["0.5.0"])
    }
}
