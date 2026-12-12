import Foundation
import Testing
@testable import DuoUpdaterCore

struct BcutAndMockplusTests {
    @Test func bcutIgnoresIntelAndDecodesTheMacNotes() async throws {
        let set = com_bilibili_bcutcreator.set
        let probe = try #require(set.probes.first)
        let arm = "https://boss.hdslb.com/bcut_pc_pkg/static/a97c4192d11a838429fb9600044e67c8/BCUT-3.11.24-23369602-arm.dmg"
        let body = #"""
            {"data":{"version":"3.11.24","info":"\u003cp\u003e【优化】体验\u003cbr/\u003e【修复】稳定性\u003c/p\u003e","package_download_url":"https://boss.hdslb.com/bcut_pc_pkg/static/2b551373e850489c924c4cbcf64aec97/BCUT-3.11.24-23369604-intel.dmg","arm_pkg_url":"\#(arm)"}}
            """#
        let server = try RecipeVerificationTests.StubServer(body: body, contentType: "application/json")
        defer { server.stop() }
        let result = await VendorProbeSource().probeDiagnostic(probe.with(url: server.url))
        let remote = try #require(result.remote)
        #expect(remote.shortVersion == "3.11.24")
        #expect(remote.downloadURL?.absoluteString == arm)
        for invalid in ["", arm.replacingOccurrences(of: "3.11.24", with: "3.11.23")] {
            #expect(VendorProbeRecipe.extractVersion(
                from: body.replacingOccurrences(of: arm, with: invalid), pattern: probe.versionPattern) == nil)
        }
        let recipe = try #require(set.changelogs.first)
        let entry = try #require(ChangelogExtractor.extract(from: body, using: recipe)?.entries.first)
        #expect(entry.items == ["【优化】体验", "【修复】稳定性"])
    }

    @Test func mockplusReadsTheCurrentVersionOnceAndKeepsQuotedNotes() throws {
        let set = com_mockplus_desktop_chinese.set
        let probe = try #require(set.probes.first)
        let body = #"""
            {"value":{"version":"3.7.1.0","updateLog":"duplicate","newerVersions":[
              {"version":"3.7.1.0","addTime":"2022-09-16T03:41:59.000Z","updateLog":"\n1.Sync\n2.Use \"Finder\"\n"},
              {"version":"2.2","addTime":"2020-12-23T01:47:06.000Z","updateLog":"\rFirst\r\rSecond\n"}]}}
            """#
        #expect(VendorProbeRecipe.extractVersion(from: body, pattern: probe.versionPattern) == "3.7.1.0")
        #expect(probe.install == nil)
        let recipe = try #require(set.changelogs.first)
        let entries = try #require(ChangelogExtractor.extract(from: body, using: recipe)?.entries)
        #expect(entries.map(\.version) == ["3.7.1.0", "2.2"])
        #expect(entries.last?.items == ["First", "Second"])
        #expect(entries.first?.items == ["Sync", #"Use "Finder""#])
    }
}
