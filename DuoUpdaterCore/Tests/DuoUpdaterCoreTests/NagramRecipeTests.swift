import Foundation
import Testing

@testable import DuoUpdaterCore

@Suite struct NagramRecipeTests {
    private static let native = "xyz.nextalone.nagram"
    private static let legacy = "xyz.nextalone.nagram.macos"
    private static let telegramFeed = URL(string: "https://mac-updates.telegram.org/updates/versions.xml")!
    private static let releaseURL = "https://github.com/NextAlone/Nagram-macOS/releases"

    @Test func ignoresTheInheritedFeedOnlyForNativeNagram() async throws {
        let source = SparkleAppcastSource(session: Self.session())
        for bundleID in [Self.native, Self.legacy] {
            let app = Self.installed(bundleID, build: "283468", feed: Self.telegramFeed)
            #expect(try await source.latestVersion(for: app) == nil)
        }
        for bundleID in ["ru.keepcoder.Telegram", "xyz.nextalone.nagram.desktop"] {
            let app = Self.installed(bundleID, build: "283468", feed: Self.telegramFeed)
            await #expect(throws: URLError.self) {
                try await source.latestVersion(for: app)
            }
        }
        let ownFeed = URL(string: "https://nagram.app/updates/versions.xml")!
        let app = Self.installed(Self.native, build: "283468", feed: ownFeed)
        await #expect(throws: URLError.self) {
            try await source.latestVersion(for: app)
        }
    }

    @Test func reportsTheNewestMatchingNativeBuildAsAManualUpdate() async throws {
        let source = GitHubReleasesSource(session: Self.session())
        let older = Self.installed(Self.native, build: "283468")
        let current = Self.installed(Self.native, build: "283469")
        let remote = try #require(try await source.latestVersion(for: older))
        #expect(remote.shortVersion == "13.2.0")
        #expect(remote.version == "283469")
        #expect(remote.downloadURL?.absoluteString == Self.releaseURL + "/tag/v13.2.0-283469-test.2")
        #expect(remote.requiresManualInstaller)
        #expect(remote.vendorInstallerKind == nil)
        #expect(remote.structuredChangelog?.entries.first?.items.contains("Fixed translation.") == true)
        #expect(UpdateChecker.evaluate(installed: older, remote: remote) == .updateAvailable(latest: "13.2.0"))
        #expect(UpdateChecker.evaluate(installed: current, remote: remote) == .upToDate)

        let legacy = Self.installed(Self.legacy, version: "13.1.0", build: "283357")
        let legacyRemote = try #require(try await source.latestVersion(for: legacy))
        #expect(legacyRemote.version == "283358")
        #expect(legacyRemote.requiresManualInstaller)
        #expect(legacyRemote.downloadURL?.lastPathComponent == "v13.1.0-283358-test.2")

        let qt = Self.installed("xyz.nextalone.nagram.desktop", version: "7.4.6.1", build: "7.4.6.1")
        #expect(try await source.latestVersion(for: qt) == nil)
        let store = Self.installed(Self.native, build: "283468", isMASApp: true)
        #expect(try await source.latestVersion(for: store) == nil)
    }

    private static func installed(
        _ id: String, version: String = "13.2.0", build: String, feed: URL? = nil, isMASApp: Bool = false
    ) -> InstalledApp {
        InstalledApp(
            name: "Nagram", bundleID: id, shortVersion: version, buildVersion: build,
            path: URL(fileURLWithPath: "/Applications/Nagram.app"),
            isMASApp: isMASApp, sparkleFeedURL: feed)
    }

    private static func session() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [ReleaseFixture.self]
        return URLSession(configuration: configuration)
    }

    private final class ReleaseFixture: URLProtocol, @unchecked Sendable {
        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

        override func startLoading() {
            guard let url = request.url, url.host == "api.github.com",
                  url.path == "/repos/NextAlone/Nagram-macOS/releases"
            else {
                client?.urlProtocol(self, didFailWithError: URLError(.unsupportedURL))
                return
            }

            let releases = [
                release("v13.5.0-285456-test.1", file: nil),
                release("v13.4.0-284200-test.1", file: "Nagram-13.2.0-283469-d82cb135.zip"),
                release("v13.3.0-283610-test.1", file: "Nagram-13.3.0-283610-a1b2c3d.zip", host: "https://other.example"),
                release("v13.2.0-283468-test.1", file: "Nagram-13.2.0-283468-cc7ea9ce.zip"),
                release("v13.2.0-283469-test.2", file: "Nagram-13.2.0-283469-d82cb135.dmg"),
                release("v13.1.0-283358-test.2", file: "Nagram-Native-13.1.0-283358-7b61e7e6.zip"),
            ]
            do {
                let data = try JSONSerialization.data(withJSONObject: releases)
                let response = try #require(HTTPURLResponse(
                    url: url, statusCode: 200, httpVersion: nil, headerFields: nil))
                client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
                client?.urlProtocol(self, didLoad: data)
                client?.urlProtocolDidFinishLoading(self)
            } catch {
                client?.urlProtocol(self, didFailWithError: error)
            }
        }

        private func release(_ tag: String, file: String?, host: String = "https://github.com") -> [String: Any] {
            let assets = file.map { name in
                [["name": name, "browser_download_url": "\(host)/NextAlone/Nagram-macOS/releases/download/\(tag)/\(name)"]]
            } ?? []
            return [
                "tag_name": tag, "prerelease": true, "draft": false, "assets": assets,
                "body": "## Fixes\n\n- Fixed translation.",
            ]
        }

        override func stopLoading() {}
    }
}
