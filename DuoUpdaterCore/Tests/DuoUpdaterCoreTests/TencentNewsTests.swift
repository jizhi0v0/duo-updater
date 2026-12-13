import Foundation
import Testing
@testable import DuoUpdaterCore

struct TencentNewsTests {
    private let digest = "76a121436815c0de2b7d328a7aa3f63c56472908a58231800099cdb340c46e5a"
        + "1d880e1602ca23874989cf4758588d3ed87acbae20dd455efff6a714e5a217d2"

    private func resolve(file: String, checksum: String) async throws -> RemoteVersion {
        let recipe = try #require(com_tencent_macNet.set.probes.first)
        let body = """
        version: 2.4.60
        files:
          - url: qqnews_2.4.60_x64_signed.zip
            sha512: \(String(repeating: "1", count: 128))
          - url: \(file)
            sha512: \(checksum)
            size: 112322370
        path: qqnews_2.4.60_arm64_signed.zip
        sha512: \(digest)
        releaseDate: 2026-12-08T03:11:01.313Z
        """
        let server = try RecipeVerificationTests.StubServer(body: body)
        defer { server.stop() }
        let result = await VendorProbeSource().probeOutcome(recipe.with(url: server.url))
        return try #require(result.remote)
    }

    @Test func armZipUsesThePublishedSHA512AndRejectsOtherBytes() async throws {
        let file = "qqnews_2.4.60_arm64_signed.zip"
        let result = try await resolve(file: file, checksum: digest)
        #expect(result.shortVersion == "2.4.60")
        #expect(result.downloadURL?.absoluteString == "https://h5.news.qq.com/qqnews-desk/mac-arm64/" + file)
        #expect(result.vendorInstallerKind == .zip)
        #expect(result.expectedSHA256 == nil)
        let expected = try #require(result.expectedSHA512)
        #expect(expected == "dqEhQ2gVwN4rfTKKeqP2PFZHKQilgjGAAJnNs0DEblodiA4WAsojh0mJz0dYWI0+2HrLriDdRV7/9qcU5aIX0g==")
        let wrong = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data("other package".utf8).write(to: wrong)
        defer { try? FileManager.default.removeItem(at: wrong) }
        do {
            try VendorInstaller.verifyChecksum(wrong, expectedBase64: expected)
            Issue.record("Accepted an archive with the wrong SHA-512")
        } catch VendorInstaller.InstallError.checksumMismatch {}
    }

    @Test func aMalformedCaptureCannotAuthorizeAnUncheckedArchive() throws {
        let recipe = try #require(com_tencent_macNet.set.probes.first)
        let spec = try #require(recipe.install)
        let file = URL(string: "https://h5.news.qq.com/qqnews-desk/mac-arm64/qqnews_2.4.60_arm64_signed.zip")!
        for checksum in ["", String(digest.dropLast()), "g" + digest.dropFirst()] {
            let result = VendorProbeSource.makeRemoteVersion(
                recipe: recipe, version: "2.4.60", install: spec,
                plan: (url: file, checksum: checksum), resolvedDownload: file)
            #expect(result.vendorInstallerKind == nil)
            #expect(result.expectedSHA512 == nil)
            #expect(result.downloadURL == recipe.downloadURL)
        }
    }

    @Test func neverFallsBackToTheLegacyDigestOrAnotherArtifact() async throws {
        let file = "qqnews_2.4.60_arm64_signed.zip"
        for (asset, checksum) in [
            (file, ""), (file, String(digest.dropLast())), (file, "g" + digest.dropFirst()),
            ("qqnews_2.4.50_arm64_signed.zip", digest), ("qqnews_2.4.60_x64_signed.zip", digest),
            ("https://other.example/" + file, digest),
        ] {
            let result = try await resolve(file: asset, checksum: checksum)
            #expect(result.shortVersion == "2.4.60")
            #expect(result.vendorInstallerKind == nil)
            #expect(result.expectedSHA512 == nil)
            #expect(result.downloadURL?.absoluteString == "https://news.qq.com/")
        }
    }
}
