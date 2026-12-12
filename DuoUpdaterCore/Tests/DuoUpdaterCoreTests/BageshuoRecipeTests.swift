import Testing
@testable import DuoUpdaterCore

@Suite struct BageshuoRecipeTests {
    @Test func manifestSelectsTheOfficialMacArchive() throws {
        let recipe = try #require(VendorProbeRegistry.recipes.first { $0.bundleID == "com.bageshuo" })
        // The live targets currently share a URL. Give Intel a distinct URL
        // here to verify that selecting the first target would be wrong.
        let manifest = #"""
        {
          "channel": "direct", "updateTrack": "direct", "version": "1.2.1",
          "platforms": {
            "darwin-x86_64": {
              "url": "https://codown.youdao.com/bageshuo/releases/1.2.1/bageshuo_1.2.1_darwin-x86_64.app.tar.gz"
            },
            "darwin-aarch64": {
              "url": "https://codown.youdao.com/bageshuo/releases/1.2.1/bageshuo_1.2.1_darwin-universal.app.tar.gz"
            }
          },
          "ver": "1.2.1"
        }
        """#
        #expect(VendorProbeRecipe.extractVersion(from: manifest, pattern: recipe.versionPattern) == "1.2.1")
        let install = try #require(recipe.install)
        guard case .bodyPattern(let pattern) = install.urlSource else {
            Issue.record("Expected the archive URL to come from the vendor manifest")
            return
        }
        #expect(install.kind == .tarGz)
        #expect(VendorProbeRecipe.extractVersion(from: manifest, pattern: pattern) ==
            "https://codown.youdao.com/bageshuo/releases/1.2.1/bageshuo_1.2.1_darwin-universal.app.tar.gz")
    }

    @Test func changelogShowsOnlyVisibleStableMacReleases() throws {
        let recipe = try #require(ChangelogRecipeRegistry.recipe(forBundleID: "com.bageshuo", channel: .stable))
        let format = try #require(recipe.structuredFormat)
        // The page allows omitted summary/sections. Give the hidden row a
        // stable status to exercise visibility independently of test status.
        let response = #"""
        {"success":true,"data":{"schemaVersion":1,"platforms":{
          "mac":[
            {"version":"1.2.1","date":"2026-12-07","status":"stable","visible":true,
             "title":"叭妹上线与历史记录优化",
             "changes":["新伙伴「叭妹」上线，陪你一起叭。","优化历史记录页面。","修复已知问题，优化使用体验。"]},
            {"version":"1.2.0","status":"stable","visible":true,
             "title":"叭哥伙伴与实时预览优化","summary":"叭哥伙伴上线。"},
            {"visible":false},
            {"version":"1.1.0","visible":true,
             "title":"实时预览与历史记录云同步"},
            {"version":"1.0.31","date":"2026-08-31","status":"stable","visible":false,
             "title":"录音与分享体验优化","summary":"","sections":[],"changes":["优化录音状态提示。","优化词语提示与分享卡片。"]},
            {"version":"1.0.7","date":"2026-08-04","status":"testing","visible":true,
             "title":"应用内检查更新","summary":"","sections":[],"changes":["支持自动检查更新，也可手动检查。","支持查看更新说明与下载进度。"]}
          ],
          "windows":[
            {"version":"1.3.1","date":"2026-12-07","status":"stable","visible":true,
             "title":"叭妹上线与历史记录优化","summary":"","sections":[],"changes":["优化历史记录页面。"]}
          ]
        }}}
        """#
        let changelog = try #require(StructuredChangelogDecoder.decode(
            response, format: format, channel: recipe.channel, maxEntries: recipe.maxEntries))
        #expect(changelog.entries.map(\.version) == ["1.2.1", "1.2.0", "1.1.0"])
        #expect(changelog.entries.first?.date == "2026-12-07")
        #expect(changelog.entries.first?.items.count == 3)
        let summaryOnly = try #require(changelog.entries.first { $0.version == "1.2.0" })
        #expect(summaryOnly.date == nil)
        #expect(summaryOnly.items == ["叭哥伙伴上线。"])
        #expect(changelog.entries.last?.title == "实时预览与历史记录云同步")
        #expect(changelog.entries.last?.items == [])
    }
}
