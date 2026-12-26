import Foundation
import Testing
@testable import DuoUpdaterCore

@Suite struct CNBatchTwoRecipeTests {
    @Test func traeCNUsesTheDomesticDesktopAsset() throws {
        let asset = "https://lf-cdn.trae.com.cn/obj/trae-com-cn/pkg/app/releases/stable/2.3.113839/darwin/TRAE_CN-darwin-arm64.dmg"
        let body = """
        {"data":{"manifest":{"darwin":{"versions":[
          {"region":"cn","arch":"intel","url":"https://lf-cdn.trae.com.cn/obj/trae-com-cn/pkg/app/releases/stable/2.3.113839/darwin/TRAE_CN-darwin-x64.dmg","version":"3.4.30"},
          {"region":"cn","arch":"apple","url":"\(asset)","version":"3.4.30"}]}},
          "solo":{"manifest":{"darwin":{"versions":[{"region":"cn","arch":"apple","version":"0.2.1"}]}}}}}
        """
        let recipe = try #require(cn_trae_app.set.probes.first)
        let read = try TraeProbeRecipeTests.read(recipe, body)
        #expect(read.version == "3.4.30")
        #expect(read.url == asset)
        #expect(try TraeProbeRecipeTests.read(recipe, TraeProbeRecipeTests.body).url == nil)
        let otherProduct = body.replacingOccurrences(of: "TRAE_CN-", with: "TraeWork_CN-")
        #expect(try TraeProbeRecipeTests.read(recipe, otherProduct).url == nil)
    }

    @Test func codeBuddyUsesTheInstalledProductsBuildNumber() async throws {
        let fixture = #"""
        {"version":"5.0.0.45707234","url":"https://download.codebuddy.cn/aiide/darwin-arm64/CodeBuddy-darwin-arm64-5.0.0.45707234-80058dbc-cn.zip","productVersion":"5.0.0.45707234","sha256hash":"05a08e830c0422df530114a4c1cb6c3a4e5b3961230d80b55dd38070136f926c","timestamp":1796430434}
        """#
        let scanner = AppScanner(testflight: TestFlightInventory(macRows: []))
        let old = try #require(scanner.readApp(at: codeBuddy(
            version: "4.12.4", product: ["genieVersion": "4.12.4", "version": "1.106.1"])))
        let current = try #require(scanner.readApp(at: codeBuddy(
            version: "5.0.0", product: [
                "genieVersion": "5.0.0", "genieUpdateVersion": "5.0.0.45707234", "version": "1.122.1",
            ])))
        let server = try RecipeVerificationTests.StubServer(body: fixture)
        defer { server.stop() }
        let recipe = try #require(com_tencent_codebuddycn.set.probes.first)
        let source = VendorProbeSource(recipes: [recipe.with(url: server.url)])
        let remote = try #require(await source.probeDiagnostic(for: old)?.remote)
        #expect(remote.shortVersion == "5.0.0")
        #expect(remote.version == "5.0.0.45707234")
        #expect(remote.expectedSHA256 == "05a08e830c0422df530114a4c1cb6c3a4e5b3961230d80b55dd38070136f926c")
        #expect(remote.downloadURL?.lastPathComponent == "CodeBuddy-darwin-arm64-5.0.0.45707234-80058dbc-cn.zip")
        #expect(UpdateChecker.evaluate(installed: old, remote: remote) == .updateAvailable(latest: "5.0.0"))
        #expect(UpdateChecker.evaluate(installed: current, remote: remote) == .upToDate)
    }

    @Test func codeBuddyRecognizesTheRenamedChineseIDEArchive() async throws {
        let fixture = #"{"version":"5.1.0.46905490","url":"https://download.codebuddy.cn/aiide/darwin-arm64/WorkBuddyCode-darwin-arm64-5.1.0.46905490-03118aa3-cn.zip","productVersion":"5.1.0.46905490","sha256hash":"","timestamp":1797628690,"hash":"","name":"","supportsFastUpdate":false}"#
        let recipe = try #require(com_tencent_codebuddycn.set.probes.first)
        let old = try #require(AppScanner(testflight: TestFlightInventory(macRows: [])).readApp(
            at: codeBuddy(version: "5.0.0", product: ["genieVersion": "5.0.0"])))
        let server = try RecipeVerificationTests.StubServer(body: fixture)
        defer { server.stop() }
        let source = VendorProbeSource(recipes: [recipe.with(url: server.url)])
        let result = try #require(await source.probeDiagnostic(for: old))
        let remote = try #require(result.remote)
        #expect(remote.version == "5.1.0.46905490")
        #expect(remote.downloadURL?.lastPathComponent == "WorkBuddyCode-darwin-arm64-5.1.0.46905490-03118aa3-cn.zip")
        #expect(remote.expectedSHA256 == nil)
        #expect(result.warnings.contains(.checksumPatternNoMatch))
        guard case .bodyPattern(let pattern) = recipe.install?.urlSource else {
            Issue.record("Expected an IDE manifest URL")
            return
        }
        for other in ["WorkBuddy", "WorkBuddyCode-darwin-x64", "WorkBuddyCode-darwin-arm64-beta"] {
            let decoy = fixture.replacingOccurrences(of: "WorkBuddyCode-darwin-arm64", with: other)
            #expect(VendorProbeRecipe.extractVersion(from: decoy, pattern: pattern) == nil)
        }
    }

    @Test func traeCNReadsTheLastVersionInTheChineseReleaseRange() throws {
        let body = """
        <h2 tabindex="-1">2026 年 11 月 12 日（功能发布）</h2>
        <p>TRAE v3.4.19 ～ 3.4.20 版本正式发布。</p>
        <ul data-style="0"><li><strong>新增功能</strong>
        <ul data-style="1"><li>支持在侧边栏归档和恢复项目与任务。</li></ul></li></ul>
        """
        let recipe = try #require(cn_trae_app.set.changelogs.first)
        let row = try #require(ChangelogExtractor.extract(from: body, using: recipe)?.entries.first)
        #expect(row.version == "3.4.20")
        #expect(row.items == ["支持在侧边栏归档和恢复项目与任务。"])
    }

    @Test func pixPinReadsTheSelectedChannelAndThePublicMacAsset() throws {
        let betaConfig = Data(#"{"System.Update.UpgradeMode.UpgradeType#s.mac":{"t":1796697759,"v":1},"System.Update.UpgradeMode#s.mac":{"v":2},"System.Language#s.mac":{"v":"en-US"}}"#.utf8)
        #expect(try com_depthpicture_PixPin.channel(from: betaConfig) == .beta)
        #expect(try com_depthpicture_PixPin.channel(from: Data("{}".utf8)) == .stable)
        let stable = try #require(com_depthpicture_PixPin.set.probes.first { $0.channel == .stable })
        let body = """
        <a href="https://down.pixpin.cn/PixPin_win_3.6.7.0.exe" data-download-artifact="windowsInstaller">Windows</a>
        <a href="https://down.pixpin.cn/PixPin_mac_3.6.7.0_uni.dmg" data-download-artifact="macInstaller">macOS 安装包</a>
        """
        let read = try TraeProbeRecipeTests.read(stable, body)
        #expect(read.version == "3.6.7.0")
        #expect(read.url == "https://down.pixpin.cn/PixPin_mac_3.6.7.0_uni.dmg")
        let beta = try #require(com_depthpicture_PixPin.set.probes.first { $0.channel == .beta })
        let betaBody = #"<p><a href="https://download.pixpinapp.com/PixPin_mac_3.7.3.0_uni.dmg" target="_blank">安装包</a></p>"#
        #expect(try TraeProbeRecipeTests.read(beta, betaBody).version == "3.7.3.0")
    }

    @Test func codeBuddyShowsTheReleaseNotesWithoutDownloadLinks() throws {
        let body = """
        <h3 id="_5-0-0">5.0.0 <a class="header-anchor"></a></h3>
        <h4>主要更新</h4><ul><li><code>/goal</code> 支持目标驱动的开发任务</li></ul>
        <h3 id="_4-12-4-2026-11-06">4.12.4 (2026-11-06)</h3>
        <ul><li>新增自定义模型套餐设置</li><li>macOS（Apple 芯片 / arm64）：<a href="https://download.codebuddy.cn/test.dmg">下载</a></li></ul>
        """
        let recipe = try #require(com_tencent_codebuddycn.set.changelogs.first)
        let rows = try #require(ChangelogExtractor.extract(from: body, using: recipe)?.entries)
        #expect(rows.map(\.version) == ["5.0.0", "4.12.4"])
        #expect(rows[1].date == "2026-11-06")
        #expect(rows[1].items == ["新增自定义模型套餐设置"])
    }

    @Test func apifoxNotesRespectTheTrackStatedByTheBundle() throws {
        let body = """
        <h2 id="2855-alpha1">2.8.55-alpha.1</h2><code>2026-11-09</code>
        <div data-type="list-item"><div class="markdown-child-root"><section>测试报告支持重试</section></div></div>
        <h2 id="2854">2.8.54</h2><code>2026-11-09</code>
        <div data-type="list-item"><div class="markdown-child-root"><section>修复接口文档显示</section></div></div>
        """
        let scanner = AppScanner(testflight: TestFlightInventory(macRows: []))
        for (manifestChannel, releaseChannel, title) in [
            ("alpha", ReleaseChannel.alpha, "2.8.55-alpha.1"), ("latest", .stable, "2.8.54"),
        ] {
            let bundle = try appBundle(name: "Apifox", id: "cn.apifox.app", version: title)
            let config = bundle.appending(path: "Contents/Resources/app-update.yml")
            try """
            provider: generic
            url: https://api.apifox.cn/api/v1/configs/client-updates/\(title)/mac-arm64/
            channel: \(manifestChannel)
            """.write(to: config, atomically: true, encoding: .utf8)
            let app = try #require(scanner.readApp(at: bundle))
            #expect(app.releaseChannel == releaseChannel)
            let recipe = try #require(ChangelogRecipeRegistry.recipe(
                forBundleID: app.bundleID, channel: app.releaseChannel))
            let rows = try #require(ChangelogExtractor.extract(from: body, using: recipe)?.entries)
            #expect(rows.map(\.version) == [title])
        }
    }

    @Test func finalShellExtractsTheBundleVersionAndOnlyOffersTheWebsite() throws {
        let recipe = try #require(finalshell.set.probes.first)
        let metadata = #"""
        <pkg-info identifier="st" version="0">
          <bundle path="./FinalShell.app" id="st" CFBundleShortVersionString="4.6.5" CFBundleVersion="4.6.5"/>
        </pkg-info>
        """#
        #expect(VendorProbeRecipe.extractVersion(from: metadata, pattern: recipe.versionPattern) == "4.6.5")
        #expect(recipe.install == nil)
        #expect(recipe.downloadURL?.host == "www.hostbuf.com")
        let other = InstalledApp(
            name: "Other", bundleID: "st", shortVersion: "1", buildVersion: "1",
            path: URL(fileURLWithPath: "/Other.app"), isMASApp: false, sparkleFeedURL: nil)
        #expect(other.recipeBundleID == nil)
        #expect(ChangelogRecipeSelection.recipe(for: UpdateResult(app: other, remote: nil, status: .unknown)) == nil)
        let finalShell = InstalledApp(
            name: "Renamed", bundleID: "st", shortVersion: "4.6.5", buildVersion: "4.6.5",
            path: URL(fileURLWithPath: "/Renamed.app"), isMASApp: false, sparkleFeedURL: nil,
            metadataName: "FinalShell")
        #expect(finalShell.recipeBundleID == "st")
    }

    private func codeBuddy(version: String, product: [String: String]) throws -> URL {
        let app = try appBundle(name: "CodeBuddy CN", id: "com.tencent.codebuddycn", version: version)
        let resources = app.appending(path: "Contents/Resources/app")
        try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)
        try JSONSerialization.data(withJSONObject: product).write(to: resources.appending(path: "product.json"))
        return app
    }

    private func appBundle(name: String, id: String, version: String) throws -> URL {
        let app = TestScratch.directory("cn-batch-two").appending(path: "\(name).app")
        try FileManager.default.createDirectory(
            at: app.appending(path: "Contents/Resources"), withIntermediateDirectories: true)
        let info = [
            "CFBundleIdentifier": id, "CFBundleName": name, "CFBundlePackageType": "APPL",
            "CFBundleShortVersionString": version, "CFBundleVersion": version,
        ]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            .write(to: app.appending(path: "Contents/Info.plist"))
        return app
    }
}
