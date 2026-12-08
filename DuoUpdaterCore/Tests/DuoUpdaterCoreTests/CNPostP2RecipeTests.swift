import Testing
@testable import DuoUpdaterCore

// Trimmed responses from the vendors’ public Mac download pages.
private let tencent = #"""
{"data":[{"app":"Windows","name":"Windows","title":"Windows 客户端","version":"11.193.2252.0","updateDate":"2026-12-02T10:49:38.000Z","downloadLink":"https://dldir1.qq.com/qqtv/TencentVideo11.193.2252.0.exe?support_redirect=1","versionDetail":"全新播放器，沉浸享受高品质影音；桌面迷你模式，让追剧触手可及；新版导航样式，频道切换更方便；频道页面全新改版，沉浸式找片更高效；近期热播好剧，升级观看体验更佳；"},{"app":"Mac","name":"Mac","title":"Mac 客户端","version":"2.194.0","updateDate":"2026-12-04T07:05:04.000Z","downloadLink":"https://dldir1.qq.com/qqtv/mac/TencentVideo2.194.0.55976.dmg?support_redirect=1","versionDetail":"长按方向右键开启倍速能力，让视频播放更便捷；多窗口播放器灵活切换，一次满足您的多重观影需求；轻松发影评，边追边评分享好剧；近期热播好剧，升级观看体验更加；"}]}
"""#

private let qishui = #"""
{"pc_download":{"darwin":{"universal":{"url":"https://lf-luna-release.qishui.com/obj/luna-release/3.9.0/573639681/SodaMusic-v3.9.0-official-darwin_universal.dmg"},"x64":{"url":"https://lf-luna-release.qishui.com/obj/luna-release/3.9.0/573639681/SodaMusic-v3.9.0-official-darwin_x64.dmg"},"arm64":{"url":"https://lf-luna-release.qishui.com/obj/luna-release/3.9.0/573639681/SodaMusic-v3.9.0-official-darwin_arm64.dmg"}}}}
"""#

private let iqiyi = #"""
{"mainDownload":{"system":"macos","title":"爱奇艺电脑客户端","focus":{"title":"两京十五日"},"version":"17.11.1","time":"2026-11-18更新","updateInfo":{"text":"1. 《折月亮》《小城良方》《八仙！》热播中 $$$$2. 短剧漫剧支持独立窗口，窗口随心调追剧更自在 $$$$3. 优化部分功能体验，修复一些已知问题"}},"downloads":[{"system":"windows","selected":false,"text":"下载 Windows 版","url":"https://dl-static.iqiyi.com/hz/IQIYIsetup_w05n.exe","version":"14.11.5.10379"},{"system":"macos","selected":true,"text":"下载 macOS 安装包","url":"https://static-d.iqiyi.com/ext/common/iQIYIMedia_271.dmg","version":"17.11.1","time":"2026-11-18更新"},{"system":"harmonyos","selected":false,"text":"下载鸿蒙版","url":"https://appgallery.huawei.com/app/detail?id=com.qiyi.video.hmy.pc","version":"17.11.0"}]}
"""#

private let mango = #"""
{title:"Mac端下载",sub_title:d,btn1_image:"https:\u002F\u002Fugc.hitv.com\u002Fplatform_oss\u002FC54088348E584FE2883FEC1BA09DE9DB.png",btn1_name:k,btn1_url:"https:\u002F\u002Fdownload.imgo.tv\u002Fapp\u002Fmac\u002F6.6.1\u002Fmgtv-mango2-6.6.1.dmg"}
"""#

private let taobao = #"""
{"lastedVersion":"3.0.1"}
"""#

private let qihoo = #"""
href="https://sedl.360tpcdn.com/cse/360Browser_for_mac_16.0.1098.0.pkg"
href="https://sedl.360tpcdn.com/cse/360Browser_for_mac_arm_16.0.1098.0.pkg"
"""#

private struct OfficialMacDownload: Sendable {
    let bundleID: String
    let body: String
    let version: String
    let asset: String
    var build: String? = nil
}

@Test(arguments: [
    OfficialMacDownload(bundleID: "com.tencent.tenvideo", body: tencent, version: "2.194.0",
        asset: "https://dldir1.qq.com/qqtv/mac/TencentVideo2.194.0.55976.dmg?support_redirect=1",
        build: "55976"),
    OfficialMacDownload(bundleID: "com.soda.music", body: qishui, version: "3.9.0",
        asset: "https://lf-luna-release.qishui.com/obj/luna-release/3.9.0/573639681/SodaMusic-v3.9.0-official-darwin_arm64.dmg"),
    OfficialMacDownload(bundleID: "com.iqiyi.player", body: iqiyi, version: "17.11.1",
        asset: "https://static-d.iqiyi.com/ext/common/iQIYIMedia_271.dmg"),
    OfficialMacDownload(bundleID: "com.mgtv.pcclientx", body: mango, version: "6.6.1",
        asset: "https://download.imgo.tv/app/mac/6.6.1/mgtv-mango2-6.6.1.dmg"),
    OfficialMacDownload(bundleID: "com.taobao.desktop", body: taobao, version: "3.0.1",
        asset: "https://tblifecdn.taobao.com/taobaopc/shop/taobao-setup-darwin-arm64-3.0.1.dmg"),
])
private func cnPostP2OfficialDownloadUsesTheMacVersionAndArtifact(_ sample: OfficialMacDownload) async throws {
    let recipe = try #require(VendorProbeRegistry.recipes.first { $0.bundleID == sample.bundleID })
    let server = try RecipeVerificationTests.StubServer(body: sample.body)
    defer { server.stop() }
    let result = await VendorProbeSource().probeDiagnostic(recipe.with(url: server.url))
    let remote = try #require(result.remote)
    #expect(remote.shortVersion == sample.version)
    #expect(remote.version == sample.build)
    if sample.bundleID == "com.tencent.tenvideo" {
        #expect(remote.publishedAt == ReleaseDate.parse("2026-12-04T07:05:04Z"))
    }
    if sample.bundleID == "com.iqiyi.player" {
        #expect(remote.vendorDay != nil)
        #expect(remote.publishedAt == nil)
    }
    #expect(remote.downloadURL?.absoluteString == sample.asset)
}

@Test func cnPostP2TencentAndIQIYINotesDescribeTheDirectMacRelease() throws {
    let tencentRecipe = try #require(ChangelogRecipeRegistry.recipe(forBundleID: "com.tencent.tenvideo"))
    let tencentNotes = try #require(ChangelogExtractor.extract(from: tencent, using: tencentRecipe))
    let tencentEntry = try #require(tencentNotes.entries.first)
    #expect(tencentEntry.version == "2.194.0")
    #expect(tencentEntry.date == "2026-12-04")
    #expect(tencentEntry.items.count == 4)

    let iqiyiRecipe = try #require(ChangelogRecipeRegistry.recipe(forBundleID: "com.iqiyi.player"))
    let iqiyiNotes = try #require(ChangelogExtractor.extract(from: iqiyi, using: iqiyiRecipe))
    let iqiyiEntry = try #require(iqiyiNotes.entries.first)
    #expect(iqiyiEntry.version == "17.11.1")
    #expect(iqiyiEntry.date == "2026-11-18")
    #expect(iqiyiEntry.items.count == 3)
    #expect(iqiyiEntry.items.last == "优化部分功能体验，修复一些已知问题")
    // This date spelling is emitted by the same API for other platforms.
    let nonPaddedDate = iqiyi.replacingOccurrences(of: "2026-11-18", with: "2026-12-7")
    let nonPaddedNotes = try #require(ChangelogExtractor.extract(from: nonPaddedDate, using: iqiyiRecipe))
    #expect(nonPaddedNotes.entries.first?.date == "2026-12-7")
}

@Test func cnPostP2QihooUsesItsAppleSiliconVersionAndOnlyAppliesTo16() async throws {
    let recipe = try #require(VendorProbeRegistry.recipes.first { $0.bundleID == "net.qihoo.360browser" })
    #expect(recipe.matchesInstalled(version: "16.0.1098.0"))
    #expect(!recipe.matchesInstalled(version: "14.5.1070.0"))
    #expect(recipe.install == nil)
    let intelLink = try #require(qihoo.split(separator: "\n").first)
    #expect(VendorProbeRecipe.extractVersion(from: String(intelLink), pattern: recipe.versionPattern) == nil)

    let server = try RecipeVerificationTests.StubServer(body: qihoo)
    defer { server.stop() }
    let result = await VendorProbeSource().probeDiagnostic(recipe.with(url: server.url))
    let remote = try #require(result.remote)
    #expect(remote.shortVersion == "16.0.1098.0")
}
