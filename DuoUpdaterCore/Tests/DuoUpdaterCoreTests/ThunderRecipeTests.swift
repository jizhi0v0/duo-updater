import Testing
@testable import DuoUpdaterCore

struct ThunderRecipeTests {
    // Trimmed from the vendor's RSS search feed. The current release is
    // uncategorized, yet the exact Mac title and note block are present.
    @Test func readsCurrentAndPreviousMacReleaseNotes() throws {
        let body = #"""
        <item>
            <title>【Mac迅雷 V5.80.9】新版本发布啦！</title>
            <pubDate>Thu, 12 Nov 2026 07:10:50 +0000</pubDate>
            <category><![CDATA[未分类]]></category>
            <content:encoded><![CDATA[<p>下载地址：</p>
        <article><a href="https://down.sandai.net/mac/thunder_5.80.9.66681.dmg">https://down.sandai.net/mac/thunder_5.80.9.66681.dmg</a></article>
        <p>&nbsp;</p>
        <article>
        <p>更新内容：</p>
        <p>修复已知问题，提升稳定性&nbsp;</p>
        </article>
        ]]></content:encoded>
        </item>
        <item>
            <title>【Mac迅雷 V5.80.8】新版本发布啦！</title>
            <pubDate>Tue, 15 Sep 2026 12:12:37 +0000</pubDate>
            <category><![CDATA[Mac迅雷]]></category>
            <content:encoded><![CDATA[<p>下载地址：</p>
        <p><a href="https://down.sandai.net/mac/thunder_5.80.8.66675.dmg">https://down.sandai.net/mac/thunder_5.80.8.66675.dmg</a></p>
        <article>
        <p>更新内容：</p>
        <p>修复已知问题，提升稳定性&nbsp;</p>
        </article>
        ]]></content:encoded>
        </item>
        """#
        let recipe = try #require(ChangelogRecipeRegistry.recipe(forBundleID: "com.xunlei.Thunder"))
        let changelog = try #require(ChangelogExtractor.extract(from: body, using: recipe))
        #expect(changelog.entries.map(\.version) == ["5.80.9", "5.80.8"])
        #expect(changelog.entries.first?.date == "Thu, 12 Nov 2026 07:10:50 +0000")
        #expect(changelog.entries.map(\.items) == [["修复已知问题，提升稳定性"], ["修复已知问题，提升稳定性"]])
    }
}
