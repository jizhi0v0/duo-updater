import Foundation
import Testing
@testable import DuoUpdaterCore

@Suite struct CNOfficeFeedTests {
    @Test func mubuChoosesThePublicMacVersion() async throws {
        let recipe = try #require(com_mubu_desktop.set.probes.first)
        let fixture = #"{"code":0,"data":{"windows":"7.1.0","mac":"6.2.1"}}"#
        let server = try RecipeVerificationTests.StubServer(body: fixture)
        defer { server.stop() }
        let result = await VendorProbeSource().probeOutcome(recipe.with(url: server.url))
        let remote = try #require(result.remote)
        #expect(remote.shortVersion == "6.2.1")
        #expect(remote.downloadURL?.absoluteString == "https://assets.mubu.com/client/6.2.1/Mubu-6.2.1-arm64.dmg")
        for invalid in [
            #"{"data":{"windows":"7.1.0"},"beta":{"mac":"6.2.2"}}"#,
            fixture.replacingOccurrences(of: "6.2.1", with: "6.3.0-rc.1"),
        ] {
            #expect(VendorProbeRecipe.extractVersion(from: invalid, pattern: recipe.versionPattern) == nil)
        }
    }

    @Test func cadReaderComparesFourPartBuildAndReadsMacNotes() async throws {
        let recipe = try #require(com_glodonyuntu_cadreadermac.set.probes.first)
        let log = try #require(com_glodonyuntu_cadreadermac.set.changelogs.first)
        let url = "https://yuntu-f.kuaicad.com/app/CADReaderMac_5.2.5.17.dmg"
        let fixture = #"""
        {"ret":1,"body":{"name":"CadMac","url":"\#(url)","pageUrl":"<br/>本次更新<br/><span style=\"color:red\">1、增加PDF转CAD功能</span><br/>最近更新<br/><span>1、增加打印功能</span>","version":"5.2.5.17"}}
        """#
        let server = try RecipeVerificationTests.StubServer(body: fixture)
        defer { server.stop() }
        let result = await VendorProbeSource().probeOutcome(recipe.with(url: server.url))
        let remote = try #require(result.remote)
        #expect(remote.version == "5.2.5.17")
        #expect(remote.downloadURL?.absoluteString == url)
        let notes = try #require(ChangelogService.parse(log, body: fixture))
        #expect(notes.entries.first?.version == "5.2.5.17")
        #expect(notes.entries.first?.items == ["增加PDF转CAD功能", "增加打印功能"])
        let windows = fixture.replacingOccurrences(of: "CadMac", with: "CadWin")
        #expect(ChangelogService.parse(log, body: windows) == nil)
        for invalid in [windows, fixture.replacingOccurrences(of: "5.2.5.17.dmg", with: "5.2.5.16.dmg")] {
            #expect(VendorProbeRecipe.extractVersion(from: invalid, pattern: recipe.versionPattern) == nil)
        }
    }
}
