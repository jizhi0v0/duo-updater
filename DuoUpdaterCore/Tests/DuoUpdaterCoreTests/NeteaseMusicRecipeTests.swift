import Testing
@testable import DuoUpdaterCore

private let bundleID = "com.netease.163music"

@Test func neteaseMusicReadsWebsiteBuildDisplayVersionAndNativeAsset() throws {
    let body = #"{"code":200,"data":{"appVer":"3.1.14","buildVer":"3459","downloadUrl":"https://d1.music.126.net/dmusic/NeteaseCloudMusic_Music_official_3.1.14.3459_arm64.dmg"},"message":""}"#
    let recipe = try #require(VendorProbeRegistry.recipes.first {
        $0.bundleID == bundleID && $0.channel == .stable
    })
    #expect(recipe.versionIsBuild)
    #expect(VendorProbeRecipe.extractVersion(from: body, pattern: recipe.versionPattern) == "3459")
    let display = try #require(recipe.displayVersionPattern)
    #expect(VendorProbeRecipe.extractVersion(from: body, pattern: display) == "3.1.14")
    let install = try #require(recipe.install)
    #expect(install.kind == .dmg)
    guard case let .bodyPattern(asset) = install.urlSource else {
        Issue.record("Expected the arm64 DMG from the release object")
        return
    }
    #expect(VendorProbeRecipe.extractVersion(from: body, pattern: asset)
        == "https://d1.music.126.net/dmusic/NeteaseCloudMusic_Music_official_3.1.14.3459_arm64.dmg")
}

@Test func neteaseMusicKeepsNotesAndTitleWithinTheirAppcastItem() throws {
    let fixture = #"""
    <item>
    <description>
          <![CDATA[
            <ul>
              <li>3.0新版本升级</li>
            </ul>
          ]]>
    </description>
    <title>3.1.8</title>
    <pubDate>周五, 05 6月 2026 11:16:29 +0800</pubDate>
    <sparkle:minimumSystemVersion>10.14</sparkle:minimumSystemVersion>
    </item>
    <item>
    <title>2.3.3</title>
    <description>
          <![CDATA[
            <ul>
              <li>千呼万唤的touchbar歌词显示功能终于来啦~</li>
              <li>搜索框支持热搜榜功能</li>
            </ul>
          ]]>
    </description>
    <pubDate>周四, 03 12月 2020 21:00:50 +0800</pubDate>
    <sparkle:minimumSystemVersion>10.12</sparkle:minimumSystemVersion>
    </item>
    """#
    let recipe = try #require(ChangelogRecipeRegistry.recipe(forBundleID: bundleID, channel: .stable))
    let changelog = try #require(ChangelogExtractor.extract(from: fixture, using: recipe))
    #expect(changelog.entries.map(\.version) == ["3.1.8", "2.3.3"])
    #expect(changelog.entries.first?.date == "周五, 05 6月 2026 11:16:29 +0800")
    #expect(changelog.entries.first?.items == ["3.0新版本升级"])
    #expect(changelog.entries.last?.items.count == 2)
    #expect(changelog.entries.last?.items.last == "搜索框支持热搜榜功能")
}
