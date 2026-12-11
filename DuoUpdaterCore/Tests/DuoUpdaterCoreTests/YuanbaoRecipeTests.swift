import Foundation
import Testing
@testable import DuoUpdaterCore

struct YuanbaoRecipeTests {
    @Test func officialMacDownloadReportsBothVersionsEvenWhenTheBuildDecreases() async throws {
        // The public download response also advertises a different Windows build.
        let body = #"""
        {"pcDownloadUrl":{
            "browserPlugin":"https://hy-openapi-pulbic.hunyuan.tencent.com/app/plugin/%E5%85%83%E5%AE%9D%E6%8F%92%E4%BB%B6.zip",
            "mac":"https://cdn-hybrid-prod.hunyuan.tencent.com/Desktop/official/51d9ac5d9ce57067ce614583b2f22eaa/yuanbao_2.96.0.604_universal.dmg",
            "windows":"https://cdn-hybrid-prod.hunyuan.tencent.com/Desktop/official/cce12553d50c571b1d9f8d0c8132e0ee/yuanbao_2.96.0.603_x64.exe"
        }}
        """#
        let probe = try #require(com_tencent_yuanbao.set.probes.first)
        let server = try RecipeVerificationTests.StubServer(body: body)
        defer { server.stop() }
        let outcome = await VendorProbeSource().probeOutcome(probe.with(url: server.url))
        let remote = try #require(outcome.remote)
        #expect(remote.shortVersion == "2.96.0")
        #expect(remote.version == "604")
        #expect(remote.downloadURL?.absoluteString
                == "https://cdn-hybrid-prod.hunyuan.tencent.com/Desktop/official/51d9ac5d9ce57067ce614583b2f22eaa/yuanbao_2.96.0.604_universal.dmg")
        #expect(UpdateChecker.evaluate(installed: installed("2.95.1", "611"), remote: remote)
                == .updateAvailable(latest: "2.96.0 (604)"))
        #expect(UpdateChecker.evaluate(installed: installed("2.96.0", "604"), remote: remote) == .upToDate)
    }

    @Test func aRepackageWithTheSameProductVersionIsStillAnUpdate() async throws {
        let body = #"""
        {"pcDownloadUrl":{"mac":"https://cdn-hybrid-prod.hunyuan.tencent.com/Desktop/official/600d5a0783f91832e4263737c043a082/yuanbao_2.29.0.647_universal.dmg"}}
        """#
        let probe = try #require(com_tencent_yuanbao.set.probes.first)
        let server = try RecipeVerificationTests.StubServer(body: body)
        defer { server.stop() }
        let outcome = await VendorProbeSource().probeOutcome(probe.with(url: server.url))
        let remote = try #require(outcome.remote)
        #expect(UpdateChecker.evaluate(installed: installed("2.29.0", "640"), remote: remote)
                == .updateAvailable(latest: "2.29.0 (647)"))
        #expect(UpdateChecker.evaluate(installed: installed("2.29.0", "647"), remote: remote) == .upToDate)
    }

    @Test func readbackAllowsBuildResetOnlyAcrossMarketingVersions() {
        let offer = RemoteVersion(shortVersion: "2.95.1", version: "611", downloadURL: nil, sourceName: "Vendor")
        #expect(UpdateChecker.reachedInstallTarget(installed: installed("2.96.0", "604"), remote: offer) == true)
        #expect(UpdateChecker.reachedInstallTarget(installed: installed("2.95.1", "604"), remote: offer) == false)
        #expect(UpdateChecker.reachedInstallTarget(installed: installed("2.95.0", "611"), remote: offer) == false)
    }

    private func installed(_ marketing: String, _ build: String) -> InstalledApp {
        InstalledApp(name: "Yuanbao", bundleID: com_tencent_yuanbao.bundleID,
                     shortVersion: marketing, buildVersion: build,
                     path: URL(fileURLWithPath: "/Applications/元宝.app"),
                     isMASApp: false, sparkleFeedURL: nil)
    }
}
