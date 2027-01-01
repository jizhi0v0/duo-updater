import CryptoKit
import Foundation
import Testing
@testable import DuoUpdaterCore

@Suite(.serialized)
struct NSHUpdateSourceTests {
    final class Feed: URLProtocol, @unchecked Sendable {
        nonisolated(unsafe) static var routes: [String: Data] = [:]
        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
        override func startLoading() {
            let url = request.url!
            if url.absoluteString == "https://api.github.com/repos/org/cancel/releases/latest" {
                client?.urlProtocol(self, didFailWithError: URLError(.cancelled))
                return
            }
            let body = Self.routes[url.absoluteString]
            let response = HTTPURLResponse(url: url, statusCode: body == nil ? 404 : 200,
                                           httpVersion: nil, headerFields: nil)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: body ?? Data())
            client?.urlProtocolDidFinishLoading(self)
        }
        override func stopLoading() {}
    }

    static func source() -> NSHUpdateSource {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [Feed.self]
        return NSHUpdateSource(session: URLSession(configuration: configuration))
    }

    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let hash = String(repeating: "ab", count: 32)
    var manifest: Data {
        Data("""
        {"id":"org.example.demo","version":"1.1.0","notes":"- Fixed scrolling","platforms":{
        "macos-x86_64":{"url":"Intel.tar.gz","size":9,"sha256":"\(hash)"},
        "macos-aarch64":{"url":"Demo.tar.gz","size":12,"sha256":"\(hash)","deltas":[
        {"from":"3","url":"wrong.patch","size":1,"sha256":"\(hash)","base":"\(hash)","result":"\(hash)"},
        {"from":"1.0.0","url":"demo.patch","size":4,"sha256":"\(hash)","base":"\(hash)","result":"\(hash)"}]}}}
        """.utf8)
    }

    func app(_ fields: [String: Any], runtime: AppRuntime = .nsh) throws -> InstalledApp {
        let file = root.appendingPathComponent("Contents/Resources/nsh/assets/nsh-updater.json")
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let config = fields.merging(["id": "org.example.demo", "version": "1.0.0"]) { value, _ in value }
        try JSONSerialization.data(withJSONObject: config).write(to: file)
        return InstalledApp(name: "Demo", bundleID: "org.example.demo", shortVersion: "1.0.0",
                            buildVersion: "3", path: root, isMASApp: false, sparkleFeedURL: nil,
                            nshUpdateEligible: AppRuntimeDetector.permitsBundledFeed(at: root), runtime: runtime)
    }

    @Test func aCorrectedBadgeCannotEnableAPreviouslyExcludedFeed() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let installed = try app(["github": "org/demo"])
        #expect(NSHUpdateSource.Config.read(installed)?.feed != nil)
        try DesktopFixture.write(Data(), in: root, at: "Resources/app-update.yml")
        #expect(NSHUpdateSource.Config.read(installed) == nil)
        try FileManager.default.removeItem(at: root.appendingPathComponent("Contents/Resources/app-update.yml"))
        let child = root.appendingPathComponent("Contents/MacOS/Optional.app")
        try DesktopFixture.electron(in: child)
        #expect(NSHUpdateSource.Config.read(installed) == nil)
        try DesktopFixture.write(Data(), in: root, at: "Frameworks/README")
        #expect(NSHUpdateSource.Config.read(installed)?.feed != nil)
    }

    @Test func linkedChildChangesRecheckTheNSHFeedWithoutPromotingAStaleRow() throws {
        let fm = FileManager.default
        defer { try? fm.removeItem(at: root) }
        let child = root.appendingPathComponent("Contents/MacOS/Optional.app")
        let other = root.appendingPathComponent("Other.app")
        try DesktopFixture.plist(["CFBundleExecutable": "Stub"], in: other)
        try DesktopFixture.write(MachO.image([.loadDylib(DesktopFixture.appKit)]), in: other, at: "MacOS/Stub")
        try fm.createDirectory(at: child.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fm.createSymbolicLink(at: child, withDestinationURL: other)
        let installed = try app(["github": "org/demo"])
        #expect(installed.nshUpdateEligible)
        #expect(NSHUpdateSource.Config.read(installed)?.feed != nil)
        try DesktopFixture.electron(in: other)
        let excluded = try app(["github": "org/demo"])
        #expect(!excluded.nshUpdateEligible)
        #expect(NSHUpdateSource.Config.read(installed) == nil)
        try fm.removeItem(at: child)
        #expect(NSHUpdateSource.Config.read(installed)?.feed != nil)
        #expect(NSHUpdateSource.Config.read(excluded) == nil)
    }

    @Test func losingTheCompetingPackageCannotAuthorizeAnOldRow() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let marker = "Resources/app-update.yml"
        try DesktopFixture.write(Data(), in: root, at: marker)
        let stale = try app(["github": "org/cancel"])
        #expect(!stale.nshUpdateEligible)
        try FileManager.default.removeItem(at: root.appendingPathComponent("Contents/" + marker))
        let fresh = try app(["github": "org/cancel"])
        #expect(fresh.nshUpdateEligible)
        #expect(NSHUpdateSource.Config.read(fresh)?.feed != nil)
        #expect(NSHUpdateSource.Config.read(stale) == nil)
        let source = Self.source()
        Feed.routes = ["https://github.com/org/cancel/releases/latest/download/latest.json": manifest]
        #expect(try await source.latestVersion(for: stale) == nil)
        await #expect(throws: CancellationError.self) { try await source.latestVersion(for: fresh) }
    }

    @Test func signedFeedChecksOriginalBytesAndInstalledConfiguration() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let key = Curve25519.Signing.PrivateKey()
        let url = "https://example.org/app/stable.json"
        let fields: [String: Any] = ["url": url, "publicKey": key.publicKey.rawRepresentation.base64EncodedString()]
        let installed = try app(fields)
        let signature = try key.signature(for: Data("nsh-updater-manifest\0".utf8) + manifest)
        Feed.routes = [url: manifest, "https://example.org/app/latest.json.sig": signature.base64EncodedData()]
        let source = Self.source()
        let remote = try #require(try await source.latestVersion(for: installed))
        #expect(remote.downloadURL?.absoluteString == "https://example.org/app/Demo.tar.gz")
        #expect(remote.downloadSize == 12 && remote.expectedSHA256 == hash)
        #expect(remote.structuredChangelog?.entries.first?.version == "1.1.0")
        #expect(remote.installTrust == .nshSignatureOnly)
        let patch = try #require(DeltaApplier.patch(for: installed, in: remote))
        #expect(patch.format == .nsh && patch.size == 4)
        #expect(patch.url.absoluteString == "https://example.org/app/demo.patch")
        #expect(patch.fromBuild == "1.0.0" && patch.toVersion == "1.1.0")
        #expect(patch.nshHashes?.base == hash)
        var changed = installed
        changed.shortVersion = "1.0.1"
        #expect(DeltaApplier.patch(for: changed, in: remote) == nil)
        let status = UpdateChecker.evaluate(installed: installed, remote: remote)
        #expect(status == .updateAvailable(latest: "1.1.0"))
        let result = UpdateResult(app: installed, remote: remote, status: status)
        #expect(InstallCoordinator.route(for: result, requiresInstaller: false) == .vendor)
        #expect(UpdatePolicy.canAutoInstall(result, settings: UpdateSettings(
            appStoreUpdateStrategy: .full, vendorInstallPolicy: .alwaysOverwrite, allowsDigestOnlyInstalls: false),
            environment: InstallEnvironment(isHelperEnabled: false, runningAppPaths: [], stagedSelfUpdates: [:])))
        let file = root.appendingPathComponent("bad.patch")
        for count in [3, 4] {
            try Data(repeating: 0, count: count).write(to: file)
            let download = DownloadedUpdate(archiveURL: file, bytesDownloaded: Int64(count),
                                            workDir: root, appliedPatch: patch)
            do {
                try await VendorInstaller().apply(result, download: download, digestOnlyAllowed: false, onStage: { _ in })
                Issue.record("accepted invalid NSH patch")
            } catch let failure as DeltaRouteFailure {
                #expect(failure.bytesSpent == Int64(count))
            }
        }
        Feed.routes[url] = manifest + Data(" ".utf8)
        await #expect(throws: URLError.self) { try await source.latestVersion(for: installed) }
        for extra in [["source": "runtime"] as [String: Any], ["channels": ["beta": url]],
                      ["id": "org.example.other"], ["version": "0.9.0"]] {
            let copy = try app(fields.merging(extra) { _, new in new })
            #expect(try await source.latestVersion(for: copy) == nil)
        }
        #expect(try await source.latestVersion(for: app(["url": url])) == nil)
        #expect(try await source.latestVersion(for: app(fields, runtime: .native)) == nil)
    }

    @Test func unsignedGitHubNeedsThePublishedAssetDigestForAdHocInstall() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let installed = try app(["github": "org/demo"])
        let base = "https://github.com/org/demo/releases/"
        let api = "https://api.github.com/repos/org/demo/releases/latest"
        Feed.routes = [base + "latest/download/latest.json": Data(String(decoding: manifest, as: UTF8.self)
            .replacingOccurrences(of: "Demo.tar.gz", with: "My%20%44emo.tar.gz").utf8), api: Data("""
        {"tag_name":"v1.1.0","assets":[{"name":"My Demo.tar.gz","size":12,"digest":"sha256:\(hash)",
        "browser_download_url":"\(base)download/v1.1.0/My%20Demo.tar.gz"}]}
        """.utf8)]
        let source = Self.source()
        let remote = try #require(try await source.latestVersion(for: installed))
        #expect(remote.installTrust == .publishedDigestOnly && remote.vendorInstallerKind == .tarGz)
        #expect(remote.deltas.isEmpty)
        // Replace the installed configuration with another feed for the same id/version.
        _ = try app(["github": "org/other"])
        let file = root.appendingPathComponent("archive.tar.gz")
        try Data(repeating: 0, count: 12).write(to: file)
        let result = UpdateResult(app: installed, remote: remote, status: .updateAvailable(latest: "1.1.0"))
        let download = DownloadedUpdate(archiveURL: file, bytesDownloaded: 12, workDir: root)
        do {
            try await VendorInstaller().apply(result, download: download, digestOnlyAllowed: true, onStage: { _ in })
            Issue.record("accepted a changed feed")
        } catch VendorInstaller.InstallError.checksumMismatch {}
        _ = try app(["github": "org/demo"])
        do {
            try await VendorInstaller().apply(result, download: download, digestOnlyAllowed: true, onStage: { _ in })
            Issue.record("accepted a bad digest")
        } catch SignatureVerifier.VerifyError.publishedDigestMismatch {}
        let feed = base + "latest/download/latest.json"
        let valid = try #require(Feed.routes[feed])
        Feed.routes[feed] = Data(String(decoding: valid, as: UTF8.self)
            .replacingOccurrences(of: ".tar.gz", with: ".tar.gz/").utf8)
        let directory = try #require(try await source.latestVersion(for: installed))
        #expect(directory.vendorInstallerKind == nil)
        Feed.routes[feed] = valid
        Feed.routes[api] = nil
        let unconfirmed = try #require(try await source.latestVersion(for: installed))
        #expect(unconfirmed.vendorInstallerKind == nil && unconfirmed.expectedSHA256 == nil)
        #expect(unconfirmed.installTrust == .publishedDigestOnly)
        Feed.routes[base + "latest/download/latest.json"] = Data(#"{"id":"org.example.demo","version":"2.0.0","package":{}}"#.utf8)
        #expect(try await source.latestVersion(for: installed) == nil)
    }

    @Test func cancellationDuringGitHubConfirmationIsNotAHealthyFeed() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let installed = try app(["github": "org/cancel"])
        Feed.routes = ["https://github.com/org/cancel/releases/latest/download/latest.json": manifest]
        await #expect(throws: CancellationError.self) {
            try await Self.source().latestVersion(for: installed)
        }
    }

    @Test func duplicateFeedSelectorIsAmbiguousEvenWhenEscaped() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let copy = try app(["github": "org/demo"])
        #expect(NSHUpdateSource.Config.read(copy) != nil)
        let file = root.appendingPathComponent("Contents/Resources/nsh/assets/nsh-updater.json")
        try Data(#"{"name":"́Demo","id":"org.example.demo","version":"1.0.0","github":"org/demo","git\u0068ub":"org/other"}"#.utf8)
            .write(to: file)
        #expect(NSHUpdateSource.Config.read(copy) == nil)
        let utf16 = try #require(#"{"id":"org.example.demo","version":"1.0.0","github":"org/demo"}"#.data(using: .utf16LittleEndian))
        try utf16.write(to: file)
        #expect(NSHUpdateSource.Config.read(copy) == nil)
    }

    @Test func semVerPrecedence() {
        #expect(NSHVersion("1.0.0+11") == NSHVersion("1.0.0+10"))
        #expect(NSHVersion("1.0.0-beta.2")! < NSHVersion("1.0.0-beta.10")!)
        #expect(NSHVersion("1.0.0-rc")! < NSHVersion("1.0.0")!)
        #expect(NSHVersion("1.0.0-01") == nil)
    }
}
