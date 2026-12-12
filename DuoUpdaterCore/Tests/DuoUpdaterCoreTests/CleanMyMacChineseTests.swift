import Testing
@testable import DuoUpdaterCore

struct CleanMyMacChineseTests {
    @Test func earlierBuildsCanHaveWhitespaceBeforeTheClosingBracket() throws {
        let recipe = try #require(ChangelogRecipeRegistry.recipe(
            forBundleID: "com.macpaw.zh.CleanMyMac4", channel: .stable))
        let page = """
        <div class="rn-version">CleanMyMac 4.15.15</div>
        <div class="rn-list-item">修复崩溃</div><hr>
        <div class="rn-version" >CleanMyMac 4.15.9</div>
        <div class="rn-list-item">修复问题</div><hr>
        <div class="rn-version" >CleanMyMac 4.13.6</div>
        <div class="rn-list-item">改进更新程序</div></body>
        """
        let entries = try #require(ChangelogService.parse(recipe, body: page)?.entries)
        #expect(entries.map(\.version) == ["4.15.15", "4.15.9", "4.13.6"])
        #expect(entries.last?.items == ["改进更新程序"])
    }
}
