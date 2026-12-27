import Foundation
import Testing
@testable import DuoUpdaterCore

struct BudsyReleaseTests {
    private final class Releases: URLProtocol, @unchecked Sendable {
        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
        override func stopLoading() {}

        static let digest = "319dfadae457f54e738d4f369af402168b4e2b8e5c7e2c5cc3504f4552cf12b7"
        static func release(_ version: String, file: String? = nil, prerelease: Bool = false) -> String {
            let name = file ?? "Budsy-\(version).dmg"
            let checksum = version == "1.6.2" ? digest : String(repeating: "a", count: 64)
            let base = "https://github.com/vedatkilic/budsy/releases/download/v\(version)"
            return """
            {"tag_name":"v\(version)","prerelease":\(prerelease),"draft":false,
             "body":"**New**\\n- **Update notices.** Release \(version) is available.\\n\\n**Fixed**\\n- Corrected status.\\n\\n**Install / upgrade**\\n- Download the DMG.",
             "assets":[{"name":"Budsy-\(version).zip","browser_download_url":"\(base)/Budsy-\(version).zip"},
                       {"name":"\(name)","browser_download_url":"\(base)/\(name)","digest":"sha256:\(checksum)"}]}
            """
        }

        static let preview = release("1.7.0", prerelease: true)
        static let list = "[" + [
            release("1.6.1"), preview, release("1.8.0-rc.1"),
            release("1.9.0").replacingOccurrences(of: #""prerelease":false,"#, with: ""),
            release("1.6.3", file: "Budsy-1.6.0.dmg"), release("1.6.2"),
        ].joined(separator: ",") + "]"

        override func startLoading() {
            let url = request.url!
            // A valid backport may be designated latest while the release list
            // already contains a newer signed stable build.
            let body = url.lastPathComponent == "latest" ? Self.release("1.6.1") : Self.list
            let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(body.utf8))
            client?.urlProtocolDidFinishLoading(self)
        }
    }

    private final class IncompleteFallback: URLProtocol, @unchecked Sendable {
        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
        override func stopLoading() {}
        override func startLoading() {
            let url = request.url!
            let incomplete = Releases.release("1.6.2").replacingOccurrences(of: #""draft":false,"#, with: "")
            let body = url.lastPathComponent == "latest" ? incomplete : "[\(Releases.preview)]"
            let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(body.utf8))
            client?.urlProtocolDidFinishLoading(self)
        }
    }

    @Test func aFallbackWithNoDraftFlagIsNotAStableRelease() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [IncompleteFallback.self]
        let source = GitHubReleasesSource(token: "fixture", session: URLSession(configuration: config))
        let offer = try await source.latestVersion(for: installed("com.nivorbit.budsy", "1.6.1"))
        #expect(offer == nil)
    }

    private func installed(_ id: String, _ version: String, store: Bool = false) -> InstalledApp {
        InstalledApp(
            name: "Budsy", bundleID: id, shortVersion: version, buildVersion: nil,
            path: URL(fileURLWithPath: "/Applications/Budsy.app"), isMASApp: store, sparkleFeedURL: nil)
    }

    @Test func onlyTheSignedGenerationGetsAnInstaller() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [Releases.self]
        let source = GitHubReleasesSource(token: "fixture", session: URLSession(configuration: config))
        let id = "com.nivorbit.budsy"
        let store = installed(id, "1.6.1", store: true)
        #expect(try await source.latestVersion(for: store) == nil)
        #expect(ChangelogRecipeSelection.recipe(for: UpdateResult(app: store, remote: nil, status: .unknown)) == nil)

        for app in [installed("com.nivorbit.budsapp", "1.2.1"), installed("com.nivorbit.galaxybuds", "1.4.2"),
                    installed(id, "1.6.1")] {
            let offer = try #require(try await source.latestVersion(for: app))
            let status = UpdateChecker.evaluate(installed: app, remote: offer)
            #expect(status == .updateAvailable(latest: "1.6.2"))
            let result = UpdateResult(app: app, remote: offer, status: status)
            let recipe = try #require(ChangelogRecipeSelection.recipe(for: result))
            let notes = try #require(ChangelogService.parse(recipe, body: Releases.list))
            #expect(notes.entries.map(\.version) == ["1.6.2", "1.6.1"])
            #expect(notes.entries.first?.items.first?.contains("Release 1.6.2") == true)
            #expect(notes.entries.first?.content == [
                .heading("New"), .note("**Update notices.** Release 1.6.2 is available."),
                .heading("Fixed"), .note("Corrected status.")
            ])
            #expect(offer.structuredChangelog?.entries.first?.content == notes.entries.first?.content)

            guard app.bundleID == id else {
                #expect(offer.requiresManualInstaller)
                #expect(offer.vendorInstallerKind == nil)
                #expect(offer.downloadURL?.absoluteString == "https://github.com/vedatkilic/budsy/releases")
                continue
            }
            #expect(!offer.requiresManualInstaller)
            #expect(offer.vendorInstallerKind == .dmg)
            #expect(offer.downloadURL?.lastPathComponent == "Budsy-1.6.2.dmg")
            #expect(offer.expectedSHA256 == Releases.digest)
            #expect(offer.requiresExactPackageVersion)
            #expect(UpdateChecker.evaluate(installed: installed(id, "1.6.2"), remote: offer) == .upToDate)
            let dir = try DigestOnlyInstallTests.scratch("budsy")
            defer { try? FileManager.default.removeItem(at: dir) }
            let current = try await DigestOnlyInstallTests.makeApp(
                at: dir.appendingPathComponent("Current.app"), bundleID: id,
                version: "1.6.2", build: "17", signing: .sealed(identifier: nil))
            try VendorInstaller.verifyOfferedPackageVersion(app: current, remote: offer, expectedBundleID: id)
            let old = try await DigestOnlyInstallTests.makeApp(
                at: dir.appendingPathComponent("Budsy.app"), bundleID: id,
                version: "1.6.1", build: "16", signing: .sealed(identifier: nil))
            do {
                try VendorInstaller.verifyOfferedPackageVersion(app: old, remote: offer, expectedBundleID: id)
                Issue.record("Accepted a signed package from an earlier release")
            } catch VendorInstaller.InstallError.packageVersionMismatch(let expected, let downloaded) {
                #expect(expected.marketing == "1.6.2")
                #expect(downloaded.marketing == "1.6.1")
            }
        }
    }
}
