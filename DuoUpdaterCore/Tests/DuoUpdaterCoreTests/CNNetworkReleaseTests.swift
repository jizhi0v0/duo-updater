import Foundation
import Testing
@testable import DuoUpdaterCore

struct CNNetworkReleaseTests {
    @Test func clashMiKeepsTheBuildThatSeparatesPreviewAndStable() {
        #expect(com_nebula_clashmi.releaseVersion("1.0.34", build: "2002") == "1.0.34.2002")
        #expect(com_nebula_clashmi.releaseVersion("1.0.34", build: "2003") == "1.0.34.2003")
        #expect(com_nebula_clashmi.releaseVersion("1.0.34.2003", build: "2003") == "1.0.34.2003")
    }

    @Test(arguments: [
        ("com.nebula.clashmi", "v1.0.34.2002", "v1.0.33.1905"),
        ("2dust.v2rayN", "8.0.4", "7.25.6"),
    ])
    func previewHistoryIncludesStableGraduationsOnlyInThatDirection(
        bundleID: String, preview: String, stable: String
    ) throws {
        let feed = """
        [
          {"tag_name":"\(preview)","prerelease":true,"draft":false,"published_at":"2026-12-10T08:00:00Z","body":"* Preview notes"},
          {"tag_name":"\(stable)","prerelease":false,"draft":false,"published_at":"2026-12-09T08:00:00Z","body":"* Stable notes"}
        ]
        """
        let regular = try #require(ChangelogRecipeRegistry.recipe(forBundleID: bundleID, channel: .stable))
        let beta = try #require(ChangelogRecipeRegistry.recipe(forBundleID: bundleID, channel: .beta))
        #expect(ChangelogService.parse(regular, body: feed)?.entries.count == 1)
        #expect(ChangelogService.parse(beta, body: feed)?.entries.count == 2)
    }
}
