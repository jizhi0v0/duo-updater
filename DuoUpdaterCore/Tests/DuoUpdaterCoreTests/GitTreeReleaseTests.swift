import Foundation
import Testing
@testable import DuoUpdaterCore

struct GitTreeReleaseTests {
    private final class Feed: URLProtocol, @unchecked Sendable {
        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
        override func stopLoading() {}

        static let releases = #"""
        [
          {"tag_name":"v2.2.8","draft":false,"prerelease":false,"published_at":"2026-12-22T00:00:00Z","body":"- Older line",
           "assets":[{"name":"Git-Tree_2.2.8_universal.dmg","browser_download_url":"https://github.com/git-tree-app/gittree/releases/download/v2.2.8/Git-Tree_2.2.8_universal.dmg"}]},
          {"tag_name":"v4.0.0","draft":false,"prerelease":true,"body":"- Preview",
           "assets":[{"name":"Git-Tree_4.0.0_universal.dmg","browser_download_url":"https://github.com/git-tree-app/gittree/releases/download/v4.0.0/Git-Tree_4.0.0_universal.dmg"}]},
          {"tag_name":"v4.0.1-beta.1","draft":false,"prerelease":false,"body":"- Unmarked beta",
           "assets":[{"name":"Git-Tree_4.0.1-beta.1_universal.dmg","browser_download_url":"https://github.com/git-tree-app/gittree/releases/download/v4.0.1-beta.1/Git-Tree_4.0.1-beta.1_universal.dmg"}]},
          {"tag_name":"v3.5.0","draft":false,"body":"- Missing release state","published_at":"2026-12-24T00:00:00Z",
           "assets":[{"name":"Git-Tree_3.5.0_universal.dmg","browser_download_url":"https://github.com/git-tree-app/gittree/releases/download/v3.5.0/Git-Tree_3.5.0_universal.dmg"}]},
          {"tag_name":"v3.4.0","draft":false,"prerelease":false,"body":"- Alias only",
           "assets":[{"name":"Git-Tree-macOS.dmg","browser_download_url":"https://github.com/git-tree-app/gittree/releases/download/v3.4.0/Git-Tree-macOS.dmg"}]},
          {"tag_name":"v3.3.0","draft":false,"prerelease":true,"body":"- Preview under the same tag",
           "assets":[{"name":"Git-Tree_3.3.0_universal.dmg","browser_download_url":"https://github.com/git-tree-app/gittree/releases/download/v3.3.0/Git-Tree_3.3.0_universal.dmg"}]},
          {"tag_name":"v3.3.0","draft":false,"prerelease":false,"published_at":"2026-12-23T00:00:00Z","body":"- Wrong image",
           "assets":[{"name":"Git-Tree_3.2.0_universal.dmg","browser_download_url":"https://github.com/git-tree-app/gittree/releases/download/v3.3.0/Git-Tree_3.2.0_universal.dmg"}]},
          {"tag_name":"v3.2.2","draft":false,"prerelease":false,"body":"- Mismatched link",
           "assets":[{"name":"Git-Tree_3.2.2_universal.dmg","browser_download_url":"https://github.com/git-tree-app/gittree/releases/download/v3.2.0/Git-Tree_3.2.2_universal.dmg"}]},
          {"tag_name":"v3.2.1","draft":false,"prerelease":false,"published_at":"2026-12-21T01:36:41Z",
           "body":"# GitTree v3.2.1\n\n## What’s new\n\n- Split diff highlights only the lines that changed.\n\n## ما الجديد\n\n- تمييز الفروق\n\n## Install\n\n- Install instructions",
           "assets":[
             {"name":"Git-Tree-macOS.dmg","browser_download_url":"https://github.com/git-tree-app/gittree/releases/download/v3.2.1/Git-Tree-macOS.dmg"},
             {"name":"Git-Tree_3.2.1_universal.app.tar.gz","browser_download_url":"https://github.com/git-tree-app/gittree/releases/download/v3.2.1/Git-Tree_3.2.1_universal.app.tar.gz"},
             {"name":"Git-Tree_3.2.1_universal.dmg","browser_download_url":"https://github.com/git-tree-app/gittree/releases/download/v3.2.1/Git-Tree_3.2.1_universal.dmg",
              "digest":"sha256:45c6db63c6186991797a7db99f0c2c1b1b465a2cb440fc1097d5b9e805ec7dc5"}]}
        ]
        """#

        override func startLoading() {
            let url = request.url!
            #expect(url.absoluteString == "https://api.github.com/repos/git-tree-app/gittree/releases?per_page=40")
            let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(Self.releases.utf8))
            client?.urlProtocolDidFinishLoading(self)
        }
    }

    @Test func highestStableImageAndNotesAgree() async throws {
        let id = "com.eslamfaisal.opengittree"
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [Feed.self]
        let source = GitHubReleasesSource(token: "fixture", session: URLSession(configuration: config))
        let app = InstalledApp(
            name: "Git Tree", bundleID: id, shortVersion: "3.2.0", buildVersion: "3.2.0",
            path: URL(fileURLWithPath: "/Applications/Git Tree.app"), isMASApp: false, sparkleFeedURL: nil)
        let remote = try #require(try await source.latestVersion(for: app))
        #expect(remote.shortVersion == "3.2.1")
        #expect(remote.releaseHistory.map(\.version) == ["3.2.1", "2.2.8"])
        #expect(remote.downloadURL?.lastPathComponent == "Git-Tree_3.2.1_universal.dmg")
        #expect(remote.expectedSHA256 == "45c6db63c6186991797a7db99f0c2c1b1b465a2cb440fc1097d5b9e805ec7dc5")
        #expect(remote.vendorInstallerKind == .dmg)
        #expect(remote.requiresExactPackageVersion)
        let recipe = try #require(ChangelogRecipeRegistry.recipe(forBundleID: id))
        let log = try #require(ChangelogService.parse(recipe, body: Feed.releases))
        #expect(log.entries.map(\.version) == ["3.2.1", "2.2.8"])
        let latest = try #require(log.entries.first)
        #expect(latest.content == [
            .heading("What’s new"), .note("Split diff highlights only the lines that changed."),
            .heading("ما الجديد"), .note("تمييز الفروق"),
        ])
        let dir = try DigestOnlyInstallTests.scratch("git-tree")
        defer { try? FileManager.default.removeItem(at: dir) }
        let current = try await DigestOnlyInstallTests.makeApp(
            at: dir.appendingPathComponent("current/Git Tree.app"), bundleID: id,
            version: "3.2.1", build: "3.2.1", signing: .sealed(identifier: nil))
        try VendorInstaller.verifyOfferedPackageVersion(app: current, remote: remote, expectedBundleID: id)
        let older = try await DigestOnlyInstallTests.makeApp(
            at: dir.appendingPathComponent("Git Tree.app"), bundleID: id,
            version: "3.2.0", build: "3.2.0", signing: .sealed(identifier: nil))
        do {
            try VendorInstaller.verifyOfferedPackageVersion(app: older, remote: remote, expectedBundleID: id)
            Issue.record("Accepted an older Git Tree bundle under a newer release tag")
        } catch VendorInstaller.InstallError.packageVersionMismatch(let expected, let downloaded) {
            #expect(expected.marketing == "3.2.1")
            #expect(downloaded.marketing == "3.2.0")
        }
    }
}
