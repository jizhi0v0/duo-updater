import Foundation
import Testing

@testable import DuoUpdaterCore

struct HagimiMonitorDirectTests {
    @Test func onlyTheDirectEditionInheritsTheSparkleFeed() throws {
        let direct = "com.acerola.hagimi-monitor.direct"
        let feed = try #require(SparkleFeedCatalog.feed(forBundleID: direct))
        #expect(feed.absoluteString == "https://acerola-1.github.io/hagimi-monitor/appcast.xml")
        let notes = try #require(ChangelogRecipeRegistry.recipe(forBundleID: direct, channel: .stable))
        let pattern = try #require(notes.tagPattern)
        #expect(VendorProbeRecipe.extractVersion(from: "v1.8.5", pattern: pattern) == "1.8.5")
        #expect(VendorProbeRecipe.extractVersion(from: "v1.8.6-beta.1", pattern: pattern) == nil)

        // v0.1.0 and the current Mac App Store product use this same ID.
        let store = "com.acerola.hagimi-monitor"
        #expect(SparkleFeedCatalog.feed(forBundleID: store) == nil)
        #expect(ChangelogRecipeRegistry.recipe(forBundleID: store, channel: .stable) == nil)
    }

    @Test func earlyDirectCopiesAreDetectOnlyAndStoreCopiesStayWithTheStore() async throws {
        let id = "com.acerola.hagimi-monitor"
        let rule = try #require(GitHubReleaseRegistry.rules.first { $0.bundleID == id })
        #expect(rule.installAssetPattern == nil)
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [ReleaseStub.self]
        let source = GitHubReleasesSource(rules: [rule], session: URLSession(configuration: config))
        func installed(store: Bool) -> InstalledApp {
            InstalledApp(
                name: "HagimiMonitor", bundleID: id, shortVersion: "0.2.0", buildVersion: "1",
                path: URL(fileURLWithPath: "/Applications/ZZFixture-HagimiMonitor.app"),
                isMASApp: store, sparkleFeedURL: nil, releaseChannel: .stable)
        }
        let old = try await source.latestVersion(for: installed(store: false))
        #expect(old?.shortVersion == "1.8.5")
        #expect(old?.requiresManualInstaller == true)
        #expect(old?.vendorInstallerKind == nil)
        #expect(old?.downloadURL?.absoluteString == "https://github.com/Acerola-1/hagimi-monitor/releases")
        #expect(try await source.latestVersion(for: installed(store: true)) == nil)
    }

    private final class ReleaseStub: URLProtocol, @unchecked Sendable {
        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
        override func startLoading() {
            let release = """
            {"tag_name":"v1.8.5","name":"1.8.5","draft":false,"prerelease":false,
             "published_at":"2026-12-03T00:41:02Z","body":"Release notes",
             "html_url":"https://github.com/Acerola-1/hagimi-monitor/releases/tag/v1.8.5",
             "assets":[{"name":"HagimiMonitor.dmg","size":1000,
             "browser_download_url":"https://github.com/Acerola-1/hagimi-monitor/releases/download/v1.8.5/HagimiMonitor.dmg"}]}
            """
            let url = request.url!
            let body = url.path.hasSuffix("/latest") ? release : "[\(release)]"
            let response = HTTPURLResponse(
                url: url, statusCode: 200, httpVersion: "HTTP/1.1",
                headerFields: ["Content-Type": "application/json"])!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(body.utf8))
            client?.urlProtocolDidFinishLoading(self)
        }
        override func stopLoading() {}
    }
}
