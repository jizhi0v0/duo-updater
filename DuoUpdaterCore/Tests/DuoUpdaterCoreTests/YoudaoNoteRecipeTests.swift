import Foundation
import Testing
@testable import DuoUpdaterCore

@Suite struct YoudaoNoteRecipeTests {
    @Test func stableNotesKeepSectionsAndDropSeparatorsAndSignOff() throws {
        let manifest = """
            version: 8.2.100
            files:
              - url: 有道云笔记-8.2.100-arm64.zip
            releaseNotes: |
              【功能升级】___
              - 优化知识库、AI 助手相关已知问题___
              - 提升应用运行稳定性，减少异常情况___


              感谢你使用有道云笔记，记录，成为更好的自己！
            releaseDate: '2026-11-04T16:06:03.564Z'
            stagingPercentage: 100%
            """
        let recipe = try #require(ynote_desktop.set.changelogs.first)
        let result = try #require(ChangelogService.parse(recipe, body: manifest))
        let entry = try #require(result.entries.first)
        #expect(entry.version == "8.2.100")
        #expect(entry.date == "2026-11-04")
        #expect(entry.content.first == .heading("功能升级"))
        #expect(entry.items == ["优化知识库、AI 助手相关已知问题", "提升应用运行稳定性，减少异常情况"])
    }
}
