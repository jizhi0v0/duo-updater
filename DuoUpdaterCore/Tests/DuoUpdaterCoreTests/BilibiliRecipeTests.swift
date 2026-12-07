import Foundation
import Testing
@testable import DuoUpdaterCore

@Suite struct BilibiliRecipeTests {
    // Stable macOS manifest served by the bundle's declared updater.
    private let manifest = """
        version: 1.21.0
        files:
          - url: bilibili-v1.21.0.zip
            sha512: o1NHcAMUWN/nUxNpKNNPu1u4WiL8huUUqKsEJCOYOioeudZ/Awdf8/cnw6Ys4FIwKeloxYqZPZFM0SJacW7EDg==
            size: 184016701
          - url: bilibili-v1.21.0.dmg
            sha512: ePyDchaqbMaP58tJ4XfKC7KC7Vqlp3bXpeGDNtoeAR0Rqn5K6804KDc9lrxtN8RB8AuY8VsSM0+DKnk8ftq7IA==
            size: 191583443
        path: bilibili-v1.21.0.zip
        sha512: o1NHcAMUWN/nUxNpKNNPu1u4WiL8huUUqKsEJCOYOioeudZ/Awdf8/cnw6Ys4FIwKeloxYqZPZFM0SJacW7EDg==
        releaseDate: '2026-12-04T11:14:10.208Z'
        news: |
          我们对使用体验进行了一轮优化并解决了一些bug~~
        forceUpdate: 1.9.0
        isShowUpdate: 1.9.0
        stagingPercentage: 100
        """

    @Test func theOfficialDiskImageUsesTheAdvertisedVersionsDMGDigest() async throws {
        let recipe = try #require(com_bilibili_bilibilipc.set.probes.first)
        let mixedManifest = manifest.replacingOccurrences(of: "files:\n", with: """
            files:
              - url: bilibili-v1.19.0.dmg
                sha512: fcvO4sc6/bcryQZfdoBdXV3M8G7JCgGobcCP4hQVZBhanNoPsp8Zx4yDywnqPr5/8Xl3YC9WNhq7165YqJGu7w==

            """)
        let server = try RecipeVerificationTests.StubServer(body: mixedManifest)
        defer { server.stop() }
        let probe = await VendorProbeSource().probeOutcome(recipe.with(url: server.url))
        let remote = try #require(probe.remote)
        #expect(remote.shortVersion == "1.21.0")
        #expect(remote.expectedSHA512
            == "ePyDchaqbMaP58tJ4XfKC7KC7Vqlp3bXpeGDNtoeAR0Rqn5K6804KDc9lrxtN8RB8AuY8VsSM0+DKnk8ftq7IA==")
        let advancedManifest = manifest.replacingOccurrences(of: "version: 1.21.0", with: "version: 1.22.0")
        #expect(VendorProbeRecipe.extractVersion(from: advancedManifest, pattern: recipe.versionPattern) == nil)
    }

    @Test func theChangelogUsesOnlyTheNewsBlock() throws {
        let recipe = try #require(com_bilibili_bilibilipc.set.changelogs.first)
        let changelog = try #require(ChangelogService.parse(recipe, body: manifest))
        let entry = try #require(changelog.entries.first)
        #expect(entry.version == "1.21.0")
        #expect(entry.date == "2026-12-04")
        #expect(entry.items == ["我们对使用体验进行了一轮优化并解决了一些bug~~"])
    }
}
