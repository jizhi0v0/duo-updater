import Foundation
import Testing

@testable import DuoUpdaterCore

@Suite struct NagramDesktopRecipeTests {
    private static let id = "xyz.nextalone.nagram.desktop"
    private static let releases = "https://github.com/NextAlone/Nagram-Qt/releases"
    private static let digest = String(repeating: "e", count: 64)

    @Test func publicTracksUseOnlyTheMatchingMacArchive() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [ReleaseFixture.self]
        let source = GitHubReleasesSource(session: URLSession(configuration: configuration))

        let stableApp = Self.installed("7.4.4.1")
        let stable = try #require(try await source.latestVersion(for: stableApp))
        #expect(stable.shortVersion == "7.4.6.1")
        #expect(stable.releaseChannel == .stable)
        #expect(stable.downloadURL?.absoluteString == Self.releases + "/download/v7.4.6.1/Nagram-7.4.6.1-macos.zip")
        #expect(stable.installTrust == .publishedDigestOnly)
        #expect(stable.expectedSHA256 == Self.digest)
        #expect(stable.vendorInstallerKind == .zip)

        let betaApp = Self.installed("7.4.6.2")
        let beta = try #require(try await source.latestVersion(for: betaApp))
        #expect(beta.shortVersion == "7.4.7.1")
        #expect(beta.releaseChannel == .beta)
        #expect(beta.downloadURL?.lastPathComponent == "Nagram-7.4.7.1-beta-macos.zip")
        #expect(beta.releaseHistory.map(\.version) == ["7.4.7.1", "7.4.6.2", "7.4.6.1", "7.4.4.1"])
        #expect(beta.structuredChangelog?.entries.first?.items == ["Improved update feedback."])
        #expect(UpdateChecker.evaluate(installed: betaApp, remote: beta) == .updateAvailable(latest: "7.4.7.1"))

        let betaRule = try #require(xyz_nextalone_nagram_desktop.set.githubRules.last)
        let proof = try await source.channelDiscoveryProbe(betaRule)
        #expect(proof.failure == nil)
        #expect(proof.provenVersion == "7.4.6.2")

        let optedOut = Self.installed("7.4.6.2", channel: .stable, authoritative: true)
        let optedOutRemote = try #require(try await source.latestVersion(for: optedOut))
        #expect(UpdateChecker.evaluate(installed: optedOut, remote: optedOutRemote) == .upToDate)
        #expect(try await source.latestVersion(for: Self.installed("7.4.6.1", channel: .canary)) == nil)
    }

    @Test func defaultDataDirectoryPreferencesDetermineChannel() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        #expect(NagramDesktopChannel.resolve(dataDirectory: directory) == nil)

        let beta = directory.appendingPathComponent("devversion")
        try Data("1".utf8).write(to: beta)
        #expect(NagramDesktopChannel.resolve(dataDirectory: directory)?.channel == .beta)
        try Data("0".utf8).write(to: beta)
        #expect(NagramDesktopChannel.resolve(dataDirectory: directory)?.channel == .stable)

        let ci = directory.appendingPathComponent("ciupdates")
        try Data("1".utf8).write(to: ci)
        #expect(NagramDesktopChannel.resolve(dataDirectory: directory)?.channel == .canary)
        try Data("malformed".utf8).write(to: ci)
        #expect(NagramDesktopChannel.resolve(dataDirectory: directory)?.channel == .undetermined)
    }

    @Test func compiledCIAndPortableCopiesKeepTheirOwnTrack() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let bundle = root.appendingPathComponent("Nagram Desktop.app")
        let macOS = bundle.appendingPathComponent("Contents/MacOS")
        let dataDirectory = root.appendingPathComponent("default")
        let portable = root.appendingPathComponent("NagramForcePortable/tdata")
        try FileManager.default.createDirectory(at: macOS, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: dataDirectory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let executable = "Nagram Desktop"
        let binary = macOS.appendingPathComponent(executable)
        let ciVersion = try #require("-ci.%1".data(using: .utf16LittleEndian))
        try image([("__TEXT", "__ustring", ciVersion)]).write(to: binary)
        func channel() -> ReleaseChannel? {
            NagramDesktopChannel.resolve(
                bundleURL: bundle, executable: executable, dataDirectory: dataDirectory)?.channel
        }
        #expect(channel() == .canary)
        try Data("0".utf8).write(to: dataDirectory.appendingPathComponent("ciupdates"))
        try Data("1".utf8).write(to: dataDirectory.appendingPathComponent("devversion"))
        #expect(channel() == .beta)

        try FileManager.default.createDirectory(at: portable, withIntermediateDirectories: true)
        try Data("0".utf8).write(to: portable.appendingPathComponent("ciupdates"))
        try Data("0".utf8).write(to: portable.appendingPathComponent("devversion"))
        #expect(channel() == .stable)
        try Data().write(to: portable.appendingPathComponent("alpha"))
        #expect(channel() == .alpha)
    }

    private static func installed(
        _ version: String, channel: ReleaseChannel = .stable, authoritative: Bool = false
    ) -> InstalledApp {
        InstalledApp(
            name: "Nagram Desktop", bundleID: id, shortVersion: version, buildVersion: version,
            path: URL(fileURLWithPath: "/Applications/Nagram Desktop.app"),
            isMASApp: false, sparkleFeedURL: nil,
            releaseChannel: channel, channelIsAuthoritative: authoritative)
    }

    private final class ReleaseFixture: URLProtocol, @unchecked Sendable {
        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

        override func startLoading() {
            let path = "/repos/NextAlone/Nagram-Qt/releases"
            guard let url = request.url, url.host == "api.github.com", url.path.hasPrefix(path)
            else {
                client?.urlProtocol(self, didFailWithError: URLError(.unsupportedURL))
                return
            }
            let oldStable = release("7.4.4.1")
            let stable = release("7.4.6.1")
            let beta = release("7.4.6.2-beta")
            let newest = release("7.4.7.1-beta")
            let releases = [
                release("7.4.8.1-beta", hasMac: false),
                release("7.4.8.0-beta", assetHost: "https://other.example"),
                release("7.4.7.9-beta", assetVersion: "7.4.7.1-beta"),
                oldStable, beta, stable, newest,
            ]
            let payload: Any
            let status: Int
            switch url.path {
            case path: (payload, status) = (releases, 200)
            case path + "/latest": (payload, status) = (stable, 200)
            case path + "/tags/v7.4.4.1": (payload, status) = (oldStable, 200)
            case path + "/tags/v7.4.6.2": (payload, status) = (release("7.4.6.2", hasMac: false), 200)
            case path + "/tags/v7.4.6.2-beta": (payload, status) = (beta, 200)
            default: (payload, status) = ([:], 404)
            }
            do {
                let data = try JSONSerialization.data(withJSONObject: payload)
                let response = try #require(HTTPURLResponse(
                    url: url, statusCode: status, httpVersion: nil, headerFields: nil))
                client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
                client?.urlProtocol(self, didLoad: data)
                client?.urlProtocolDidFinishLoading(self)
            } catch {
                client?.urlProtocol(self, didFailWithError: error)
            }
        }

        private func release(
            _ version: String, hasMac: Bool = true, assetHost: String = NagramDesktopRecipeTests.releases,
            assetVersion: String? = nil
        ) -> [String: Any] {
            let name = "Nagram-\(assetVersion ?? version)-macos.zip"
            return [
                "tag_name": "v\(version)", "draft": false, "prerelease": version.hasSuffix("-beta"),
                "published_at": "2026-12-01T10:00:00Z",
                "body": "## Fixes\n\n- Improved update feedback.",
                "assets": hasMac ? [[
                    "name": name, "browser_download_url": "\(assetHost)/download/v\(version)/\(name)",
                    "digest": "sha256:\(NagramDesktopRecipeTests.digest)",
                ]] : [],
            ]
        }

        override func stopLoading() {}
    }
}
