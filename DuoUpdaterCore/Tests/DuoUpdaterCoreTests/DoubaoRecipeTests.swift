import Testing
@testable import DuoUpdaterCore

// From the public Doubao desktop settings reply. The Windows installers
// deliberately keep the older version that was present in this live response.
private let doubaoSettings = #"""
{"data":{"settings":{"saman_update_address":{
    "version":"2.38.20",
    "win_x64_url":"https://lf-flow-web-cdn.doubao.com/obj/flow-doubao/doubao_pc/2.37.18/Doubao_online_installer_2.37.18.exe",
    "mac_arm_url":"https://lf-flow-web-cdn.doubao.com/obj/flow-doubao/doubao_pc/2.38.20/Doubao_universal_2.38.20.dmg",
    "release_note":"修复了一些问题",
    "mac_arm64_url":"https://lf-flow-web-cdn.doubao.com/obj/flow-doubao/doubao_pc/2.38.20/Doubao_Arm64_2.38.20.dmg"
}}}}
"""#

@Test func doubaoOfficialSettingsResolveTheMacReleaseAndInstaller() async throws {
    let recipe = try #require(VendorProbeRegistry.recipes.first { $0.bundleID == "com.bot.pc.doubao" })
    let server = try RecipeVerificationTests.StubServer(body: doubaoSettings)
    defer { server.stop() }
    let outcome = await VendorProbeSource().probeDiagnostic(recipe.with(url: server.url))
    let remote = try #require(outcome.remote)
    #expect(remote.shortVersion == "2.38.20")
    #expect(remote.downloadURL?.absoluteString ==
        "https://lf-flow-web-cdn.doubao.com/obj/flow-doubao/doubao_pc/2.38.20/Doubao_Arm64_2.38.20.dmg")
}

@Test func doubaoOfficialSettingsExposeTheCurrentStructuredNote() throws {
    let recipe = try #require(ChangelogRecipeRegistry.recipe(forBundleID: "com.bot.pc.doubao"))
    let changelog = try #require(ChangelogExtractor.extract(from: doubaoSettings, using: recipe))
    #expect(changelog.entries.map(\.version) == ["2.38.20"])
    #expect(changelog.entries.first?.items == ["修复了一些问题"])
}
