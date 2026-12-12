import Foundation
import Testing
@testable import DuoUpdaterCore

struct V2rayNReleaseTests {
    private final class Releases: URLProtocol, @unchecked Sendable {
        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

        override func startLoading() {
            let url = request.url!
            let native = HostArch.current == .arm64 ? "v2rayN-macos-arm64.dmg" : "v2rayN-macos-64.dmg"
            let other = HostArch.current == .arm64 ? "v2rayN-macos-64.dmg" : "v2rayN-macos-arm64.dmg"
            func release(_ version: String, beta: Bool, file: String) -> String {
                """
                {"tag_name":"\(version)","draft":false,"prerelease":\(beta),
                 "html_url":"https://github.com/2dust/v2rayN/releases/tag/\(version)",
                 "published_at":"2026-10-10T00:00:00Z","assets":[{"name":"\(file)",
                 "browser_download_url":"https://github.com/2dust/v2rayN/releases/download/\(version)/\(file)"}]}
                """
            }
            let stable = release("7.25.6", beta: false, file: native)
            let preview = release("8.0.4", beta: true, file: native)
            let partial = release("7.25.7", beta: false, file: "v2rayN-windows-64.zip")
            let body: String
            switch url.lastPathComponent {
            case "latest": body = partial
            case "8.0.4": body = preview
            case "7.25.6": body = stable
            default:
                let rows = [
                    release("8.0.6", beta: true, file: other),
                    release("8.0.5", beta: true, file: "v2rayN-macos-arm64.zip"),
                    // A lower backport can precede the newest compatible stable release.
                    preview, partial, release("7.25.4", beta: false, file: native), stable,
                ]
                body = "[" + rows.joined(separator: ",") + "]"
            }
            let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(body.utf8))
            client?.urlProtocolDidFinishLoading(self)
        }

        override func stopLoading() {}
    }

    @Test(arguments: [
        ("7.25.6", #"["v2rayN"]"#, ReleaseChannel.beta, "8.0.4"),
        ("8.0.4", #"["Xray"]"#, ReleaseChannel.stable, "7.25.6"),
        ("8.0.4", "[]", ReleaseChannel.stable, "7.25.6"),
        ("8.0.4", "null", ReleaseChannel.beta, "8.0.4"),
    ])
    func guiPreferencePrecedesTagDiscoveryAndRequiresNativeDMG(
        installed: String, cores: String, track: ReleaseChannel, expected: String
    ) async throws {
        let settings = TestScratch.file("v2rayN")
        try Data(#"{"CheckUpdateItem":{"CheckPreReleaseCoreTypes":\#(cores)}}"#.utf8).write(to: settings)
        let binding = _2dust_v2rayN.resolveChannel(at: settings)
        let app = InstalledApp(
            name: "v2rayN", bundleID: _2dust_v2rayN.bundleID, shortVersion: installed, buildVersion: nil,
            path: TestScratch.directory("v2rayN"), isMASApp: false, sparkleFeedURL: nil,
            releaseChannel: binding?.channel, channelIsAuthoritative: binding != nil)
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [Releases.self]
        let source = GitHubReleasesSource(
            rules: _2dust_v2rayN.set.githubRules, session: URLSession(configuration: config),
            channelStore: nil)
        let remote = try #require(try await source.latestVersion(for: app))
        #expect(remote.releaseChannel == track)
        #expect(remote.shortVersion == expected)
        #expect(remote.downloadURL?.absoluteString == "https://github.com/2dust/v2rayN/releases/tag/\(expected)")
        #expect(remote.requiresManualInstaller)
        #expect(remote.vendorInstallerKind == nil)
        let versions = track == .beta ? ["8.0.4", "7.25.6", "7.25.4"] : ["7.25.6", "7.25.4"]
        #expect(remote.releaseHistory.map(\.version) == versions)
    }

    @Test func legacyPreferenceAppliesOnlyWithoutAPerCoreChoice() throws {
        let file = TestScratch.file("v2rayN")
        func channel(_ item: String) throws -> ReleaseChannel? {
            try Data(#"{"CheckUpdateItem":\#(item)}"#.utf8).write(to: file)
            return _2dust_v2rayN.resolveChannel(at: file)?.channel
        }
        #expect(try channel(#"{"CheckPreReleaseUpdate":false}"#) == .stable)
        #expect(try channel(#"{"CheckPreReleaseUpdate":true}"#) == .beta)
        #expect(try channel(#"{"CheckPreReleaseUpdate":true,"CheckPreReleaseCoreTypes":[]}"#) == .stable)
        #expect(try channel(#"{"CheckPreReleaseUpdate":false,"CheckPreReleaseCoreTypes":["v2rayN"]}"#) == .beta)
    }

    @Test func absentAndUnreadableChoicesAreDistinct() throws {
        let file = TestScratch.file("v2rayN")
        #expect(_2dust_v2rayN.resolveChannel(at: file) == nil)
        try Data(#"{"CheckUpdateItem":{"SelectedCoreTypes":["v2rayN"]}}"#.utf8).write(to: file)
        #expect(_2dust_v2rayN.resolveChannel(at: file) == nil)
        try Data("{".utf8).write(to: file)
        #expect(_2dust_v2rayN.resolveChannel(at: file)?.channel == .undetermined)
    }
}
