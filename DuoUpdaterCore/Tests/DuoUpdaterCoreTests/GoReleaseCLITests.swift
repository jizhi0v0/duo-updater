import Foundation
import Testing
@testable import DuoUpdaterCore

struct GoReleaseCLITests {
    @Test func readsTheReleaseVersionFromTheCorrectGoMainPackage() {
        let module = "github.com/google-gemini/gemini-api-cli"
        let main = GoBuildInfo.Module(path: module, version: "v0.4.6+dirty", replacement: nil)
        func build(_ package: String, flags: String) -> GoBuildInfo {
            GoBuildInfo(goVersion: "go1.26.9", packagePath: package, main: main,
                        dependencies: [], linkerFlags: flags)
        }

        let package = module + "/cmd/gemini-api"
        let flags = #""-s -w -X main.version=0.4.6 -X main.buildTime=2026-11-10T18:46:39Z""#
        #expect(GoReleaseCLIBinary.version(in: build(package, flags: flags), tool: .geminiAPI) == "0.4.6")
        #expect(GoReleaseCLIBinary.version(in: build("google-gemini/gemini-cli/cmd/gemini", flags: flags), tool: .geminiAPI) == nil)
        #expect(GoReleaseCLIBinary.version(in: build(package, flags: "-X main.version=0.5.0-rc.1"), tool: .geminiAPI) == nil)
        #expect(GoReleaseCLIBinary.version(in: build(package, flags: "-X main.version=0.4.6 -X main.version=0.5.0"), tool: .geminiAPI) == nil)
    }

    @Test func choosesOnlyTheUniqueVerifiedAssetForTheInstalledArchitecture() throws {
        let digest = String(repeating: "a", count: 64)
        let arm = GoReleaseCLI.Published.Asset(name: "gemini-api_Darwin_arm64.tar.gz", digest: "sha256:" + digest)
        let intel = GoReleaseCLI.Published.Asset(name: "gemini-api_Darwin_x86_64.tar.gz", digest: nil)
        let provider = GoReleaseCLI(tool: .geminiAPI)
        let release = GoReleaseCLI.Published(tag_name: "v0.5.0", draft: false, prerelease: false, assets: [arm, intel])
        let archive = try #require(provider.archive(in: release, for: .arm64))
        #expect(archive.digest == digest)
        #expect(archive.url.absoluteString ==
            "https://github.com/google-gemini/gemini-api-cli/releases/download/v0.5.0/gemini-api_Darwin_arm64.tar.gz")
        #expect(provider.archive(in: release, for: .x86_64) == nil)

        let ambiguous = GoReleaseCLI.Published(tag_name: "v0.5.0", draft: false, prerelease: false,
                                                    assets: [arm, arm])
        #expect(provider.archive(in: ambiguous, for: .arm64) == nil)
    }

    @Test func readsImgCLIReleaseBuildInfoWithoutLinkerFlags() {
        let info = """
            path	github.com/djyde/img-cli/cmd/img-cli
            mod	github.com/djyde/img-cli	v0.2.1
            build	-trimpath=true
            """

        func version(_ build: String) -> String? {
            let metadata = GoBuildInfo.parse(goVersion: "go1.27.4", modinfo: build)
            return GoReleaseCLIBinary.version(in: metadata, tool: .imgCLI)
        }

        #expect(version(info + "\nbuild\tvcs.modified=false\n") == "0.2.1")
        #expect(version(info + "\nbuild\tvcs.modified=true\n") == nil)
        #expect(version(info + "\n") == nil)
        #expect(version(info.replacingOccurrences(of: "v0.2.1", with: "v0.2.1-rc.1")
                        + "\nbuild\tvcs.modified=false\n") == nil)
    }

    @Test func imgCLISelectsOnlyTheDarwinArm64Archive() throws {
        let release = GoReleaseCLI(tool: .imgCLI)
        let assets = ["img-cli_darwin_arm64.tar.gz", "img-cli_darwin_amd64.tar.gz", "img-cli_linux_arm64.tar.gz"]
            .map { GoReleaseCLI.Published.Asset(name: $0, digest: "sha256:" + String(repeating: "b", count: 64)) }
        let published = GoReleaseCLI.Published(tag_name: "v1.0.0", draft: false, prerelease: false, assets: assets)
        let archive = try #require(release.archive(in: published, for: .arm64))
        #expect(archive.url.absoluteString ==
            "https://github.com/djyde/img-cli/releases/download/v1.0.0/img-cli_darwin_arm64.tar.gz")
        #expect(release.archive(in: published, for: .x86_64) == nil)
    }

    @Test func rejectsWrongTaggedRelease() async {
        let release = GoReleaseCLI(tool: .geminiAPI) { url, purpose, _, _ in
            #expect(url.path == "/repos/google-gemini/gemini-api-cli/releases/tags/v0.4.6")
            #expect(purpose == .install)
            return Data(#"{"tag_name":"v0.5.0","draft":false,"prerelease":false,"assets":[]}"#.utf8)
        }
        await #expect(throws: GoReleaseCLI.Failure.invalidRelease) {
            try await release.tagged("0.4.6")
        }
    }

    @Test func decodesStableReleaseNotesAndHonorsRefresh() async throws {
        let release = GoReleaseCLI(tool: .geminiAPI) { url, purpose, force, _ in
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
