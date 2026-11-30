import CryptoKit
import Darwin
import Foundation
import Testing
@testable import DuoUpdaterCore

struct NuiProviderTests {
    @Test func architectureAndStaticVersion() {
        let binary = Self.binary("0.14.12")
        #expect(NuiProvider.version(in: binary) == "0.14.12")
        var foreign = binary
        foreign[4] = 0x07
        #expect(NuiRelease.Architecture(header: binary) == .arm64)
        #expect(NuiRelease.Architecture(header: foreign) == .intel)
        #expect(NuiRelease.Architecture(header: Data()) == nil)
        #expect(NuiProvider.version(in: binary + NuiProvider.versionMarker + Data("0.14.13\0".utf8)) == nil)
        #expect(NuiProvider.version(in: Self.binary("0.14.12-rc.1")) == nil)
    }

    @Test func sumsRequireTheExactAssetAndOneDigest() {
        let hash = String(repeating: "a", count: 64)
        let asset = NuiRelease.Architecture.arm64.archive
        #expect(NuiRelease.digest(in: Data("\(hash)  \(asset)\n".utf8), archiveName: asset) == hash)
        #expect(NuiRelease.digest(in: Data("\(hash)  \(asset).other\n".utf8), archiveName: asset) == nil)
        #expect(NuiRelease.digest(in: Data("\(hash)  \(asset)\n\(hash) *\(asset)\n".utf8), archiveName: asset) == nil)
    }

    @Test(arguments: NuiRelease.Architecture.allCases)
    func verifiesOldBytesAndReplacesWithThePinnedRelease(architecture: NuiRelease.Architecture) async throws {
        let fixture = try await Fixture(architecture: architecture)
        defer { fixture.cleanup() }
        let provider = fixture.provider()
        let report = await provider.check()
        let row = try #require(report.statuses.first)
        #expect(row.installedVersion == "0.14.12")
        #expect(row.latestVersion == "0.14.13")
        #expect(row.oneClick != nil)
        guard case .updated(let version) = await provider.update(row, progress: { _ in }) else {
            Issue.record("The official copy was not updated")
            return
        }
        #expect(version == "0.14.13")
        #expect(try Data(contentsOf: fixture.path) == Self.binary("0.14.13", architecture: architecture))
        #expect(await provider.check().statuses.first?.state == .upToDate)
    }

    @Test func sourceBuildAndSymlinkAreVisibleAndWithheld() async throws {
        let fixture = try await Fixture()
        defer { fixture.cleanup() }
        try (Self.binary("0.14.12") + Data([0xff])).write(to: fixture.path)
        let provider = fixture.provider()
        let source = try #require(await provider.check().statuses.first)
        #expect(source.state == .updateAvailable)
        #expect(source.withheld == .unverified)
        #expect(source.oneClick == nil)

        let original = fixture.root.appendingPathComponent("original")
        try FileManager.default.moveItem(at: fixture.path, to: original)
        try FileManager.default.createSymbolicLink(at: fixture.path, withDestinationURL: original)
        let link = try #require(await provider.check().statuses.first)
        #expect(link.withheld == .unsupportedInstaller)
        #expect(link.oneClick == nil)
    }

    @Test func customFileMetadataPreventsReplacement() async throws {
        let fixture = try await Fixture()
        defer { fixture.cleanup() }
        var value: UInt8 = 1
        try #require(setxattr(fixture.path.path, "dev.nanoui.test", &value, 1, 0, XATTR_NOFOLLOW) == 0)
        let row = try #require(await fixture.provider().check().statuses.first)
        #expect(row.state == .updateAvailable)
        #expect(row.withheld == .unsupportedInstaller)
        #expect(row.oneClick == nil)
        #expect(getxattr(fixture.path.path, "dev.nanoui.test", nil, 0, 0, XATTR_NOFOLLOW) == 1)
    }

    @Test func staleOfferAndBadArchiveLeaveTheCurrentFileAlone() async throws {
        let fixture = try await Fixture()
        defer { fixture.cleanup() }
        let provider = fixture.provider(badTargetChecksum: true)
        let row = try #require(await provider.check().statuses.first)
        #expect(row.oneClick != nil)
        guard case .failed = await provider.update(row, progress: { _ in }) else {
            Issue.record("A checksum mismatch was accepted")
            return
        }
        #expect(try Data(contentsOf: fixture.path) == Self.binary("0.14.12"))

        let altered = Self.binary("0.14.12") + Data([0xff])
        try altered.write(to: fixture.path)
        guard case .failed = await fixture.provider().update(row, progress: { _ in }) else {
            Issue.record("An installation changed after check was replaced")
            return
        }
        #expect(try Data(contentsOf: fixture.path) == altered)
    }

    private static func binary(_ version: String, architecture: NuiRelease.Architecture = .arm64) -> Data {
        Data([0xcf, 0xfa, 0xed, 0xfe, architecture == .arm64 ? 0x0c : 0x07, 0, 0, 1]) + NuiProvider.versionMarker + Data((version + "\0").utf8)
    }

    private struct Fixture {
        let root: URL
        let path: URL
        let archives: [String: Data]
        let architecture: NuiRelease.Architecture

        init(architecture: NuiRelease.Architecture = .arm64) async throws {
            self.architecture = architecture
            let fm = FileManager.default
            root = fm.temporaryDirectory.appendingPathComponent("nui-tests-\(UUID().uuidString)")
            path = root.appendingPathComponent(".local/bin/nui")
            try fm.createDirectory(at: path.deletingLastPathComponent(), withIntermediateDirectories: true)
            do {
                try Self.write(NuiProviderTests.binary("0.14.12", architecture: architecture), to: path)
                archives = try await [
                    "v0.14.12": Self.archive(version: "0.14.12", in: root, architecture: architecture),
                    "v0.14.13": Self.archive(version: "0.14.13", in: root, architecture: architecture),
                ]
            } catch {
                try? fm.removeItem(at: root)
                throw error
            }
        }

        func cleanup() { try? FileManager.default.removeItem(at: root) }

        func provider(badTargetChecksum: Bool = false) -> NuiProvider {
            NuiProvider(home: root, release: NuiRelease(fetch: { url, _, _, _ in
                if url.lastPathComponent == "latest" {
                    return Data("""
                    {"tag_name":"v0.14.13","draft":false,"prerelease":false,"assets":[
                      {"name":"\(architecture.archive)"},{"name":"SHA256SUMS"}]}
                    """.utf8)
                }
                let tag = url.deletingLastPathComponent().lastPathComponent
                let archive = try #require(archives[tag])
                if url.lastPathComponent == architecture.archive { return archive }
                #expect(url.lastPathComponent == "SHA256SUMS")
                let digest = badTargetChecksum && tag == "v0.14.13" ? String(repeating: "0", count: 64)
                    : SHA256.hash(data: archive).map { String(format: "%02x", $0) }.joined()
                return Data("\(digest)  \(architecture.archive)\n".utf8)
            }))
        }

        private static func write(_ data: Data, to path: URL) throws {
            try data.write(to: path)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: path.path)
        }

        private static func archive(version: String, in root: URL, architecture: NuiRelease.Architecture) async throws -> Data {
            let directory = root.appendingPathComponent(architecture.directory)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try write(NuiProviderTests.binary(version, architecture: architecture), to: directory.appendingPathComponent("nui"))
            let archive = root.appendingPathComponent("\(version).tar.gz")
            let tar = try await ChildProcess.run(
                "/usr/bin/tar", ["-czf", archive.path, "-C", root.path, architecture.directory],
                environment: ["PATH": "/usr/bin:/bin"],
                standardOutput: .discard, standardError: .discard,
                deadline: .init(terminateAfter: .seconds(10), killAfter: .seconds(12)),
                onCancel: .terminateChild)
            try #require(tar.succeeded)
            return try Data(contentsOf: archive)
        }
    }
}
