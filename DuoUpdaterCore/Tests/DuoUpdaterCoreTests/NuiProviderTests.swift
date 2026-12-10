import CryptoKit
import Darwin
import Foundation
import Testing
@testable import DuoUpdaterCore

struct ZigReleaseCLIProviderTests {
    @Test func architectureAndStaticVersion() {
        let binary = Self.binary("0.14.12")
        #expect(ZigReleaseCLIProvider.version(in: binary) == "0.14.12")
        var foreign = binary
        foreign[4] = 0x07
        #expect(ZigReleaseCLIProvider.version(in: foreign) == nil)
        #expect(ZigReleaseCLIProvider.version(in: Data()) == nil)
        #expect(ZigReleaseCLIProvider.version(in: binary + ZigReleaseCLIProvider.versionMarker + Data("0.14.13\0".utf8)) == nil)
        #expect(ZigReleaseCLIProvider.version(in: Self.binary("0.14.12-rc.1")) == nil)
    }

    @Test func sumsRequireTheExactAssetAndOneDigest() {
        let hash = String(repeating: "a", count: 64)
        let asset = ZigRelease.archiveName
        #expect(ZigRelease.digest(in: Data("\(hash)  \(asset)\n".utf8)) == hash)
        #expect(ZigRelease.digest(in: Data("\(hash)  \(asset).other\n".utf8)) == nil)
        #expect(ZigRelease.digest(in: Data("\(hash)  \(asset)\n\(hash) *\(asset)\n".utf8)) == nil)
    }

    @Test func verifiesOldBytesAndReplacesWithThePinnedRelease() async throws {
        let fixture = try await Fixture()
        defer { fixture.cleanup() }
        let provider = fixture.provider()
        let report = await provider.check()
        let row = try #require(report.statuses.first)
        #expect(row.installedVersion == "0.14.12")
        #expect(row.latestVersion == "0.14.13")
        #expect(row.oneClick == nil)
        #expect(row.joinsUpdateAll)
        guard case .updated(let version) = await provider.update(row, progress: { _ in }) else {
            Issue.record("The official copy was not updated")
            return
        }
        #expect(version == "0.14.13")
        #expect(try Data(contentsOf: fixture.path) == Self.binary("0.14.13"))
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
        #expect(!source.canUpdate)

        let original = fixture.root.appendingPathComponent("original")
        try FileManager.default.moveItem(at: fixture.path, to: original)
        try FileManager.default.createSymbolicLink(at: fixture.path, withDestinationURL: original)
        let link = try #require(await provider.check().statuses.first)
        #expect(link.withheld == .unsupportedInstaller)
        #expect(!link.canUpdate)
    }

    @Test func customFileMetadataPreventsReplacement() async throws {
        let fixture = try await Fixture()
        defer { fixture.cleanup() }
        var value: UInt8 = 1
        try #require(setxattr(fixture.path.path, "dev.nanoui.test", &value, 1, 0, XATTR_NOFOLLOW) == 0)
        let row = try #require(await fixture.provider().check().statuses.first)
        #expect(row.state == .updateAvailable)
        #expect(row.withheld == .unsupportedInstaller)
        #expect(!row.canUpdate)
        #expect(getxattr(fixture.path.path, "dev.nanoui.test", nil, 0, 0, XATTR_NOFOLLOW) == 1)
    }

    @Test func staleOfferAndBadArchiveLeaveTheCurrentFileAlone() async throws {
        let fixture = try await Fixture()
        defer { fixture.cleanup() }
        let provider = fixture.provider(badTargetChecksum: true)
        let row = try #require(await provider.check().statuses.first)
        #expect(row.canUpdate)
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

    private static func binary(_ version: String) -> Data {
        Data([0xcf, 0xfa, 0xed, 0xfe, 0x0c, 0, 0, 1]) + ZigReleaseCLIProvider.versionMarker + Data((version + "\0").utf8)
    }

    private struct Fixture {
        let root: URL
        let path: URL
        let archives: [String: Data]

        init() async throws {
            let fm = FileManager.default
            root = fm.temporaryDirectory.appendingPathComponent("nui-tests-\(UUID().uuidString)")
            path = root.appendingPathComponent(".local/bin/nui")
            try fm.createDirectory(at: path.deletingLastPathComponent(), withIntermediateDirectories: true)
            do {
                try Self.write(ZigReleaseCLIProviderTests.binary("0.14.12"), to: path)
                archives = try await [
                    "v0.14.12": Self.archive(version: "0.14.12", in: root),
                    "v0.14.13": Self.archive(version: "0.14.13", in: root),
                ]
            } catch {
                try? fm.removeItem(at: root)
                throw error
            }
        }

        func cleanup() { try? FileManager.default.removeItem(at: root) }

        func provider(badTargetChecksum: Bool = false) -> ZigReleaseCLIProvider {
            ZigReleaseCLIProvider(home: root, release: ZigRelease(fetch: { url, _, _, _ in
                if url.lastPathComponent == "latest" {
                    return Data("""
                    {"tag_name":"v0.14.13","draft":false,"prerelease":false,"assets":[
                      {"name":"\(ZigRelease.archiveName)"},{"name":"SHA256SUMS"}]}
                    """.utf8)
                }
                let tag = url.deletingLastPathComponent().lastPathComponent
                let archive = try #require(archives[tag])
                if url.lastPathComponent == ZigRelease.archiveName { return archive }
                #expect(url.lastPathComponent == "SHA256SUMS")
                let digest = badTargetChecksum && tag == "v0.14.13" ? String(repeating: "0", count: 64)
                    : SHA256.hash(data: archive).map { String(format: "%02x", $0) }.joined()
                return Data("\(digest)  \(ZigRelease.archiveName)\n".utf8)
            }))
        }

        private static func write(_ data: Data, to path: URL) throws {
            try data.write(to: path)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: path.path)
        }

        private static func archive(version: String, in root: URL) async throws -> Data {
            let directory = root.appendingPathComponent(ZigRelease.archiveDirectory)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try write(ZigReleaseCLIProviderTests.binary(version), to: directory.appendingPathComponent("nui"))
            let archive = root.appendingPathComponent("\(version).tar.gz")
            let tar = try await ChildProcess.run(
                "/usr/bin/tar", ["-czf", archive.path, "-C", root.path, ZigRelease.archiveDirectory],
                environment: ["PATH": "/usr/bin:/bin"],
                standardOutput: .discard, standardError: .discard,
                deadline: .init(terminateAfter: .seconds(10), killAfter: .seconds(12)),
                onCancel: .terminateChild)
            try #require(tar.succeeded)
            return try Data(contentsOf: archive)
        }
    }
}
