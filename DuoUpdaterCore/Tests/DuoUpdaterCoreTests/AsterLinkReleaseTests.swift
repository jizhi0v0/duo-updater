import Foundation
import Testing

@testable import DuoUpdaterCore

@Suite struct AsterLinkReleaseTests {
    @Test func releaseAndNotesUseShortVersionWithoutTheBuild() throws {
        let id = "com.asterlink.app"
        let rule = try #require(GitHubReleaseRegistry.rules.first { $0.bundleID == id })
        let tag = "v2.6.0+260"
        #expect(VendorProbeRecipe.extractVersion(from: tag, pattern: rule.versionPattern) == "2.6.0")
        #expect(VendorProbeRecipe.extractVersion(from: "v2.7.0+270-rc", pattern: rule.versionPattern) == nil)

        let recipe = try #require(ChangelogRecipeRegistry.recipe(forBundleID: id))
        let releases = """
        [
          {"tag_name":"v2.7.0+270-rc","draft":false,"prerelease":false,"body":"- Preview"},
          {"tag_name":"\(tag)","draft":false,"prerelease":false,
           "published_at":"2026-12-05T09:08:01Z","body":"- 收藏恢复后显示内容和分类，缺少账号的收藏可从收藏页关联后打开。"}
        ]
        """
        let log = try #require(ChangelogService.parse(recipe, body: releases))
        #expect(log.entries.map(\.version) == ["2.6.0"])
        #expect(log.entries.first?.items == ["收藏恢复后显示内容和分类，缺少账号的收藏可从收藏页关联后打开。"])
    }
}
