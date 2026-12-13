import Foundation
import Testing
@testable import DuoUpdaterCore

struct THSMacProbeTests {
    @Test func macDownloadRedirectProvidesVersionAndInstaller() throws {
        let recipe = try #require(VendorProbeRegistry.recipes.first { $0.bundleID == "cn.com.10jqka.macstock" })
        guard case .bodyPattern(let download) = recipe.install?.urlSource else {
            Issue.record("Missing download pattern")
            return
        }
        let url = "https://sp.thsi.cn/staticS3/mobileweb-upload-static-server.file/app_6/downloadcenter/ThsMac5.5.0.dmg"
        #expect(VendorProbeRecipe.extractVersion(from: url, pattern: recipe.versionPattern) == "5.5.0")
        #expect(VendorProbeRecipe.extractVersion(from: url, pattern: download) == url)
        let other = url.replacingOccurrences(of: "ThsMac", with: "ThsMacPro")
        #expect(VendorProbeRecipe.extractVersion(from: other, pattern: recipe.versionPattern) == nil)
        #expect(VendorProbeRecipe.extractVersion(from: other, pattern: download) == nil)
    }

    @Test func frenchListeningKeepsItsOwnFeedAndImprovementSection() throws {
        let recipe = try #require(ChangelogRecipeRegistry.recipe(forBundleID: "com.eusoft.ting.fr"))
        #expect(recipe.source.absoluteString == "https://static.frdic.com/pkg/ting_fr/latest-mac.yml")
        let manifest = """
        version: 26.9.1
        files:
          - url: ting_fr.zip?v=1789022633236
        releaseNotes: |-
          ### 改进
          - 视频资源可以导出为音频格式
        releaseDate: '2026-09-10T06:43:53.228Z'
        """
        let entry = try #require(ChangelogService.parse(recipe, body: manifest)?.entries.first)
        #expect(entry.version == "26.9.1")
        #expect(entry.items == ["视频资源可以导出为音频格式"])
        #expect(entry.content.contains(.heading("改进")))
    }

    @Test(arguments: ["en", "fr"])
    func tingNotesKeepEarlierImprovementsSeparate(language: String) throws {
        let recipe = try #require(ChangelogRecipeRegistry.recipe(forBundleID: "com.eusoft.ting.\(language)"))
        let manifest = """
        version: 26.11.2
        files:
          - url: ting_\(language).zip
        releaseNotes: |-
          26.11.2
          - 全新 三种夜间主题

          近期更新
          - 新增 支持调整界面字体大小
        releaseDate: '2026-12-11T01:56:52.535Z'
        """
        let entry = try #require(ChangelogService.parse(recipe, body: manifest)?.entries.first)
        #expect(entry.version == "26.11.2")
        #expect(entry.items == ["全新 三种夜间主题", "新增 支持调整界面字体大小"])
        #expect(entry.content.contains(.heading("近期更新")))
    }
}
