import Foundation
import Testing
@testable import DuoUpdaterCore

struct ApipostAndUToolsTests {
    @Test func downloadPagesSelectOnlyTheAppleSiliconRelease() async throws {
        for (family, decoy, asset, version) in [
            (com_apipost_apipost_fe_desctop_cn_8_x.set,
             "https://www.apipost.cn/dl.php?client=Mac&arch=x64&version=8.2.8",
             "https://www.apipost.cn/dl.php?client=Mac&arch=arm64&version=8.2.7", "8.2.7"),
            (org_yuanli_utools.set,
             "https://open.u-tools.cn/download/uTools-8.0.3.dmg",
             "https://open.u-tools.cn/download/uTools-8.0.2-arm64.dmg", "8.0.2"),
        ] {
            let probe = try #require(family.probes.first)
            let page = #"<a href="\#(decoy)">Intel</a><a href="\#(asset)">Apple</a>"#
            let server = try RecipeVerificationTests.StubServer(body: page, contentType: "text/html")
            defer { server.stop() }
            let result = await VendorProbeSource().probeDiagnostic(probe.with(url: server.url))
            let remote = try #require(result.remote)
            #expect(remote.shortVersion == version)
            #expect(remote.downloadURL?.absoluteString == asset)
            #expect(VendorProbeRecipe.extractVersion(
                from: page.replacingOccurrences(of: version, with: version + "-beta"),
                pattern: probe.versionPattern) == nil)
        }
    }

    @Test func apipostMajorAndServiceOnlyNotesStaySeparate() throws {
        let family = com_apipost_apipost_fe_desctop_cn_8_x.set
        let probe = try #require(family.probes.first)
        #expect(VendorProbeRecipe.extractVersion(
            from: #"<a href="https://www.apipost.cn/dl.php?client=Mac&arch=arm64&version=9.0.0">"#,
            pattern: probe.versionPattern) == nil)
        let recipe = try #require(family.changelogs.first)
        let page = """
            <h2 id="827">【8.2.7】 更新日志<a class="hash-link">​</a></h2><blockquote><p>2026-05-18</p></blockquote>
            <p>🔥 <strong> 新增</strong></p><ul><li>导入</li></ul><p>⚡ <strong> 优化</strong></p><ul><li>报告</li></ul>
            <h2>【服务能力更新】</h2><ul><li>仅服务端</li></ul>
            <h2>【8.2.1】更新日志</h2><blockquote><p>2025-08-15  </p></blockquote>
            <p>导入<br><!-- -->克隆</p></article>
            """
        let entries = try #require(ChangelogExtractor.extract(from: page, using: recipe)?.entries)
        #expect(entries.map(\.version) == ["8.2.7", "8.2.1"])
        #expect(entries.last?.items == ["导入", "克隆"])
        let entry = try #require(entries.first)
        #expect(entry.version == "8.2.7")
        #expect(entry.items == ["导入", "报告"])
        #expect(entry.content.contains(.heading("新增")))
    }

    @Test func utoolsSeparatesParagraphsAndGroupedChanges() throws {
        let recipe = try #require(org_yuanli_utools.set.changelogs.first)
        let page = """
            <h2 id="utools-v802">uTools v8.0.2</h2>
            <p>发布时间：2026-10-27</p><p>【修复】修复已知问题</p>
            <h2 id="utools-721">uTools 7.2.1</h2>
            <p>发布时间：2026-10-13</p><p>概览</p>
            <p><strong>底层升级：</strong></p><ul><li>Electron</li></ul></div>
            """
        let entries = try #require(ChangelogExtractor.extract(from: page, using: recipe)?.entries)
        #expect(entries.map(\.version) == ["8.0.2", "7.2.1"])
        #expect(entries.first?.items == ["【修复】修复已知问题"])
        #expect(entries.last?.items == ["概览", "Electron"])
        #expect(entries.last?.content.contains(.heading("底层升级：")) == true)
    }
}
