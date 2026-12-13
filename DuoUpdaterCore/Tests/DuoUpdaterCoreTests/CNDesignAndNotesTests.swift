import Foundation
import Testing
@testable import DuoUpdaterCore

@Suite struct CNDesignAndNotesTests {
    @Test func ideaShellSelectsTheAnnouncedChineseArchive() async throws {
        let recipe = try #require(com_rrd_ideashell.set.probes.first)
        let url = "https://static.ideashell.cn/desktop/artifacts/stable/darwin/arm64/2026.1209.16/cn/ideaShell-darwin-arm64-2026.1209.16.zip"
        let fixture = #"""
        {
          "currentRelease": "2026.1209.16",
          "releases": [
            {"updateTo": {"version": "0.9.41", "url": "https://static.ideashell.cn/desktop/artifacts/stable/darwin/arm64/0.9.41/ideaShell-darwin-arm64-0.9.41.zip"}},
            {"updateTo": {"version": "2026.1209.16", "url": "\#(url)"}},
            {"updateTo": {"version": "2026.1209.18", "url": "https://example.org/newer.zip"}}
          ]
        }
        """#
        let server = try RecipeVerificationTests.StubServer(body: fixture)
        defer { server.stop() }
        let result = await VendorProbeSource().probeOutcome(recipe.with(url: server.url))
        let remote = try #require(result.remote)
        #expect(remote.shortVersion == "2026.1209.16")
        #expect(remote.downloadURL?.absoluteString == url)
        for invalid in [
            fixture.replacingOccurrences(of: "/cn/", with: "/us/"),
            fixture.replacingOccurrences(of: "2026.1209.16.zip", with: "2026.1209.10.zip"),
            fixture.replacingOccurrences(of: #""version": "2026.1209.16""#, with: #""version": "2026.1209.10""#),
            fixture.replacingOccurrences(of: #""currentRelease": "2026.1209.16""#, with: #""currentRelease": "2026.1209.18""#),
        ] {
            #expect(VendorProbeRecipe.extractVersion(from: invalid, pattern: recipe.versionPattern) == nil)
        }
    }

    @Test func sinaKeepsChangesUnderTheirDesktopVersion() throws {
        let recipe = try #require(com_sina_stock_desktop.set.changelogs.first)
        let fixture = #"""
        <div class="dl">V1.2.5</div>
        <div class="log-ver"><p class="v">V1.2.4<span class="log-badge">Latest</span></p></div>
        <div class="log-body">
          <p class="log-group">新功能 · Features</p><ul><li><span>自选股分时预览</span></li></ul>
          <p class="log-group">优化与修复 · Improvements</p><ul><li><span>滚动加载优化</span></li></ul>
        </div>
        <div class="log-ver"><p class="v">V1.2.3</p></div>
        <div class="log-body"><ul><li><span>优化预览</span></li></ul></div>
        """#
        let notes = try #require(ChangelogService.parse(recipe, body: fixture))
        #expect(notes.entries.map(\.version) == ["1.2.4", "1.2.3"])
        #expect(notes.entries.first?.items == ["自选股分时预览", "滚动加载优化"])
        #expect(notes.entries.last?.items == ["优化预览"])
    }
}
