import Foundation
import Testing
@testable import DuoUpdaterCore

@Suite struct OmniDiskSweeperRecipeTests {
    @Test func selectsTrackAndKeepsArchiveAndDigestTogether() async throws {
        let stable = "https://downloads.omnigroup.com/software/macOS/11/OmniDiskSweeper-1.16.txz"
        let preview = "https://omnistaging.omnigroup.com/omnidisksweeper/releases/OmniDiskSweeper-v39.0.20-6f79ab659a-Test.tbz2"
        let stableDigest = String(repeating: "a", count: 64)
        let previewDigest = String(repeating: "b", count: 64)
        let feed = """
            <item><title>OmniDiskSweeper 1.17 test v39.0.20</title>
            <omniappcast:marketingVersion>1.17</omniappcast:marketingVersion>
            <omniappcast:buildVersion>39.0.20</omniappcast:buildVersion>
            <omniappcast:updateTrack>test</omniappcast:updateTrack>
            <omniappcast:minimumSystemVersion>v14.0</omniappcast:minimumSystemVersion>
            <enclosure url="\(preview)" omniappcast:sha2-256="\(previewDigest)"/>
            </item>
            <item><title>OmniDiskSweeper 1.16</title>
            <omniappcast:marketingVersion>1.16</omniappcast:marketingVersion>
            <omniappcast:buildVersion>39.0.8</omniappcast:buildVersion>
            <omniappcast:updateTrack/>
            <omniappcast:minimumSystemVersion>v11.0</omniappcast:minimumSystemVersion>
            <enclosure url="\(stable.replacingOccurrences(of: ".txz", with: ".dmg"))" omniappcast:sha256="\(previewDigest)"/>
            <enclosure url="\(stable)" omniappcast:sha256="\(stableDigest)"/>
            </item>
            """
        let server = try RecipeVerificationTests.StubServer(body: feed, contentType: "application/rss+xml")
        defer { server.stop() }
        let family = com_omnigroup_OmniDiskSweeper.set
        let source = VendorProbeSource(recipes: family.probes.map { $0.with(url: server.url) })
        for (track, version, build, url, digest) in [
            (ReleaseChannel.stable, "1.16", "39.0.8", stable, stableDigest),
            (.preview, "1.17 test", "39.0.20", preview, previewDigest),
        ] {
            let app = InstalledApp(name: "OmniDiskSweeper", bundleID: com_omnigroup_OmniDiskSweeper.bundleID,
                shortVersion: "1.15.1", buildVersion: "38.0.0",
                path: URL(fileURLWithPath: "/Applications/OmniDiskSweeper.app"),
                isMASApp: false, sparkleFeedURL: nil, releaseChannel: track)
            let answer = try #require(try await source.latestVersion(for: app))
            #expect(answer.shortVersion == version)
            #expect(answer.version == build)
            #expect(answer.downloadURL?.absoluteString == url)
            #expect(answer.expectedSHA256 == digest)
            #expect(answer.requiresExactPackageVersion)
        }

        let promotedFeed = feed.replacingOccurrences(of: "39.0.8", with: "39.0.21")
        let promoted = try RecipeVerificationTests.StubServer(body: promotedFeed, contentType: "application/rss+xml")
        defer { promoted.stop() }
        let testApp = InstalledApp(name: "OmniDiskSweeper", bundleID: com_omnigroup_OmniDiskSweeper.bundleID,
            shortVersion: "1.15.1", buildVersion: "38.0.0",
            path: URL(fileURLWithPath: "/Applications/OmniDiskSweeper.app"),
            isMASApp: false, sparkleFeedURL: nil, releaseChannel: .preview)
        let promotedSource = VendorProbeSource(recipes: family.probes.map { $0.with(url: promoted.url) })
        let result = await UpdateChecker(sources: [promotedSource]).check(testApp)
        #expect(result.remote?.version == "39.0.21")
        #expect(result.remote?.downloadURL?.absoluteString == stable)
        #expect(result.remote?.expectedSHA256 == stableDigest)
        #expect(ChangelogRecipeSelection.recipe(for: result)?.channel == .stable)
    }

    @Test func routesTestCopiesWithoutOverridingOtherTracks() {
        let channel = com_omnigroup_OmniDiskSweeper.channel
        #expect(channel("", nil) == .stable)
        #expect(channel("test", nil) == .preview)
        #expect(channel("", ["test"]) == .preview)
        #expect(channel("internal", nil) == .undetermined)
        #expect(channel("", "test") == .undetermined)
    }
}
