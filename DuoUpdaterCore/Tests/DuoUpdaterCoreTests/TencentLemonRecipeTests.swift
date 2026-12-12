import Testing
@testable import DuoUpdaterCore

struct TencentLemonRecipeTests {
    private let payload = #"""
    {
        "channelPkgs":{"1":"https://webcdn.m.qq.com/lemon/lemon_1_5.0.1.dmg"},
        "logs":[{"version":"5.3.4","updateDate":"2026/7/1","packageSize":"66.86MB","versionInfo":"1.修复磁盘空间分析偶发崩溃。---br---2.修复进程端口页面闪退问题 。"}],
        "latest":{"version":"5.3.10","updateDate":"2026/11/26","downloadurl":"https://pm.myapp.com/invc/xfspeed/qqpcmgr/module_update/25ADB6BD8E4477801EBE9C19D2F6AC3D/Lemon5.3.10.dmg"}
    }
    """#

    @Test func mainDownloadTakesPrecedenceOverHistoryAndDistributorBuilds() throws {
        let recipe = try #require(VendorProbeRegistry.recipes.first { $0.bundleID == "com.tencent.Lemon" })
        #expect(VendorProbeRecipe.extractVersion(from: payload, pattern: recipe.versionPattern) == "5.3.10")
        let install = try #require(recipe.install)
        guard case .bodyPattern(let pattern) = install.urlSource else {
            Issue.record("Expected the current official DMG from latest")
            return
        }
        #expect(VendorProbeRecipe.extractVersion(from: payload, pattern: pattern) ==
            "https://pm.myapp.com/invc/xfspeed/qqpcmgr/module_update/25ADB6BD8E4477801EBE9C19D2F6AC3D/Lemon5.3.10.dmg")
    }

    @Test func changelogSeparatesNumberedItems() throws {
        let recipe = try #require(ChangelogRecipeRegistry.recipe(forBundleID: "com.tencent.Lemon", channel: .stable))
        let entry = try #require(ChangelogService.parse(recipe, body: payload)?.entries.first)
        #expect(entry.version == "5.3.4")
        #expect(entry.items == ["修复磁盘空间分析偶发崩溃。", "修复进程端口页面闪退问题 。"])
    }
}
