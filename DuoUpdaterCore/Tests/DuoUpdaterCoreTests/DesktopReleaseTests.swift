import Foundation
import Testing

@testable import DuoUpdaterCore

@Suite struct DesktopReleaseTests {
    typealias Unic = app_uniclipboard_desktop

    private func app(_ id: String, _ version: String, _ build: String? = nil) -> InstalledApp {
        InstalledApp(name: id, bundleID: id, shortVersion: version, buildVersion: build,
                     path: URL(fileURLWithPath: "/Applications/Test.app"), isMASApp: false, sparkleFeedURL: nil)
    }

    @Test func desktopChannelIsScopedToDesktopPreferences() {
        #expect(Unic.channel(in: "# [desktop]\n# update_channel = 'alpha'") == .stable)
        #expect(Unic.channel(in: "[desktop]\nupdate_channel = \"alpha\" # explicit") == .alpha)
        #expect(Unic.channel(in: "[desktop]\nupdate_channel='nightly'") == .undetermined)
        #expect(Unic.channel(in: "[desktop]\n\"update_channel\" = \"alpha\"") == .alpha)
        #expect(Unic.channel(in: "['desktop']\n'update_channel' = 'alpha'") == .alpha)
        #expect(Unic.channel(in: "desktop.update_channel = 'alpha'") == .alpha)
        #expect(Unic.channel(in: "desktop = {update_channel='alpha'}") == .undetermined)
        #expect(Unic.channel(in: "[other]\nupdate_channel='alpha'") == .stable)
    }

    // Signed digest from the desktop stable manifest for 2.7.0 build 9.
    private let artifact = """
    {"platform":"darwin-arm64","format":"app.tar.gz","updater":true,"size":60172797,
     "downloadUrl":"https://release.uniclipboard.app/artifacts/desktop/2.7.0/build.9/uniclipboard-2.7.0-build.9-darwin-arm64.app.tar.gz",
     "sha256":"e42d4266dc20cdfb2e2ba0bd1c07725f504574f5943e23ae1db9231781426fd7",
     "signature":"NtPsF7twx5eEN5aoFcbqdmzpchyd9gttTeZKpIkSy6eYlzMyER7OJ8Uhh4tQ6fNZMhvpENLNC4G2Uz6Ae+qFAg=="}
    """

    @Test func desktopReleaseUsesSignedArmArchiveAndNumericBuild() throws {
        func offer(_ assets: String, channel: ReleaseChannel = .stable) -> RemoteVersion? {
            Unic.offer("""
            {"product":"desktop","channel":"stable","version":"2.7.0","buildNumber":"9","artifacts":[\(assets)]}
            """, channel: channel, allowInstall: true)
        }
        let x64 = artifact.replacingOccurrences(of: "darwin-arm64", with: "darwin-amd64")
        let remote = try #require(offer(x64 + "," + artifact))
        #expect(remote.vendorInstallerKind == .tarGz)
        #expect(remote.downloadSize == 60172797)
        #expect(RecipeSanity.remoteBehindInstalled(
            remote: remote, installedMarketing: "2.6.0", installedBuild: "10", bundleID: Unic.bundleID) == nil)
        #expect(RecipeSanity.remoteBehindInstalled(
            remote: remote, installedMarketing: "2.7.0", installedBuild: "10", bundleID: Unic.bundleID) != nil)
        #expect(remote.requiresExactPackageVersion)
        #expect(offer(artifact, channel: .alpha) == nil)
        #expect(offer(x64) == nil)
        #expect(offer(artifact + "," + artifact) == nil)
        #expect(offer(artifact.replacingOccurrences(of: "e42d", with: "a42d")) == nil)
        #expect(offer(artifact.replacingOccurrences(of: "https:", with: "http:")) == nil)
        #expect(UpdateChecker.evaluate(installed: app(Unic.bundleID, "2.7.0", "10"), remote: remote) == .upToDate)
        #expect(UpdateChecker.evaluate(installed: app(Unic.bundleID, "2.8.0", "1"), remote: remote) == .upToDate)
        guard case .updateAvailable = UpdateChecker.evaluate(
            installed: app(Unic.bundleID, "2.7.0", "7"), remote: remote) else {
            Issue.record("missing build 9 update")
            return
        }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let resources = root.appending(path: "Contents/Resources")
        try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)
        for build in [7, 9] {
            try Data("""
            {"product":"desktop","version":"2.7.0","build_number":\(build),"target":"darwin-arm64"}
            """.utf8).write(to: resources.appending(path: "release-identity.json"))
            #expect(Unic.matchesIdentity(root, offer: remote) == (build == 9))
        }
    }

    @Test func deskflowPinsOneImageAndPreservesNonzeroRevisions() throws {
        let rule = try #require(org_deskflow_deskflow.set.githubRules.first)
        let name = "deskflow-1.27.0-macos-arm64.dmg"
        let url = URL(string: "https://github.com/deskflow/deskflow/releases/download/v1.27.0/" + name)!
        func count(_ tag: String, copies: Int = 1) -> Int {
            rule.taggedMacImages(in: .init(
                tag: tag, body: nil, htmlURL: nil, publishedAt: nil,
                assets: Array(repeating: (name, url, nil), count: copies),
                isPrerelease: false, isDraft: false, hasExplicitReleaseState: true)).count
        }
        #expect(count("v1.27.0") == 1)
        #expect(count("v1.27.0", copies: 2) == 0)
        #expect(count("v1.27.1") == 0)
        #expect(count("continuous") == 0)
        #expect(!VersionComparator.isNewer("1.27.0.0", than: "1.27.0"))
        #expect(VersionComparator.isNewer("1.27.0.1", than: "1.27.0.0"))
    }

    @Test func unsignedOrInvalidPackagesStayManual() throws {
        for (id, tag, version) in [
            ("sparkle.app", "1.26.11", "1.26.11"), ("www.itdp.cn", "notepad-v3.9.3", "3.9.3"),
            ("com.auto-plugin.milkup", "v1.0.18", "1.0.18"),
        ] {
            let rule = try #require(GitHubReleaseRegistry.rules.first { $0.bundleID == id })
            #expect(rule.installAssetPattern == nil)
            #expect(VendorProbeRecipe.extractVersion(from: tag, pattern: rule.versionPattern) == version)
            #expect(VendorProbeRecipe.extractVersion(from: "rolling", pattern: rule.versionPattern) == nil)
        }
    }
}
