import Foundation
import Testing

@testable import DuoUpdaterCore

@Suite struct PrediditRecipeTests {
    @Test(arguments: [
        ("com.example.kazumi", "2.5.0", "2026-12-13T11:51:25Z", "修复倍速播放时弹幕缺失或重复的问题"),
        ("com.example.oneanime", "1.4.7", "2026-08-27T10:29:42Z", "修复特定情况下全屏无法退出的问题"),
    ])
    func releasesAndNotesExcludeUnflaggedPreviews(
        _ sample: (id: String, version: String, published: String, note: String)
    ) throws {
        let rule = try #require(GitHubReleaseRegistry.rules.first { $0.bundleID == sample.id })
        func version(_ tag: String) -> String? {
            VendorProbeRecipe.extractVersion(from: tag, pattern: rule.versionPattern)
        }
        #expect(version(sample.version) == sample.version)
        #expect(version("3.0") == "3.0")
        #expect(version("3.0.0-rc.1") == nil)

        let recipe = try #require(ChangelogRecipeRegistry.recipe(forBundleID: sample.id))
        let releases = """
        [
          {"tag_name":"3.0.0-rc.1","draft":false,"prerelease":false,"body":"- Preview"},
          {"tag_name":"\(sample.version)","draft":false,"prerelease":false,
           "published_at":"\(sample.published)","body":"- \(sample.note)"}
        ]
        """
        let log = try #require(ChangelogService.parse(recipe, body: releases))
        #expect(log.entries.map(\.version) == [sample.version])
        #expect(log.entries.first?.items == [sample.note])
    }
}
