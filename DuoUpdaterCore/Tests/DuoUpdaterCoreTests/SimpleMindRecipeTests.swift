import Foundation
import Testing
@testable import DuoUpdaterCore

@Suite struct SimpleMindRecipeTests {
    private let downloadPage = #"""
        <h3>Download</h3>
        <p>SimpleMind Pro for Mac, latest version, full edition for registered customers.</p>
        <p><a href="https://modelmakertools.com/simplemind/SM2Mac_Path/SimpleMindMacOS2103b3430.dmg"><img src="./static/download_mac.png" alt="Download"></a></p>
        <p><b>Version: 2.10.3 b3430</b><br>
        Requires <b>MacOS 12.0</b> or newer</p>
        <!--
        <h3>Upcoming update</h3>
        <p><a href="https://modelmakertools.com/simplemind/SM2Mac_Path/SimpleMindMacOS2100b3379.dmg"><img src="./static/download_mac.png"></a></p>
        <p><b>Version: 2.10.0 b3379</b></p>
        -->
        <h3>Older versions</h3>
        <p><b>Version: 2.7.0 b3117</b><br />
        The last version that works with macOS 10.15<br />
        <a href="https://modelmakertools.com/simplemind/SM2Mac_Path/SimpleMindMacOS270b3117.dmg">Download</a><br />
        </p>
        """#

    @Test func fullEditionUsesTheCurrentBuildAndItsDmg() async throws {
        let recipe = try #require(com_modelmakertools_simplemindosx.set.probes.first)
        let server = try RecipeVerificationTests.StubServer(body: downloadPage, contentType: "text/html")
        defer { server.stop() }

        let result = await VendorProbeSource().probeDiagnostic(recipe.with(url: server.url))
        let remote = try #require(result.remote)

        #expect(remote.shortVersion == "2.10.3")
        #expect(remote.version == "2.10.3430")
        let earlierBuild = InstalledApp(
            name: "SimpleMind Pro", bundleID: recipe.bundleID,
            shortVersion: "2.10.3", buildVersion: "2.10.3416",
            path: URL(fileURLWithPath: "/Applications/SimpleMind Pro.app"),
            isMASApp: false, sparkleFeedURL: nil)
        #expect(UpdateChecker.evaluate(installed: earlierBuild, remote: remote) == .updateAvailable(latest: "2.10.3"))
        #expect(remote.downloadURL?.lastPathComponent == "SimpleMindMacOS2103b3430.dmg")
        #expect(VendorProbeRecipe.extractVersion(
            from: downloadPage.replacingOccurrences(of: "Version: 2.10.3 b3430", with: "Version: 2.10.4 b3430"),
            pattern: recipe.versionPattern) == nil)
        #expect(VendorProbeRecipe.extractVersion(
            from: downloadPage.replacingOccurrences(of: "Version: 2.10.3 b3430", with: "Version: 2.10.3 b3431"),
            pattern: recipe.versionPattern) == nil)
        #expect(VendorProbeRecipe.extractVersion(
            from: downloadPage.replacingOccurrences(of: "SimpleMindMacOS2103", with: "SimpleMindMacOS2113"),
            pattern: recipe.versionPattern) == nil)
        #expect(VendorProbeRecipe.extractVersion(
            from: downloadPage.replacingOccurrences(of: "latest version", with: "older version"),
            pattern: recipe.versionPattern) == nil)
    }

    @Test func macHistorySeparatesVersionsAndKeepsTheirEntries() throws {
        let recipe = try #require(com_modelmakertools_simplemindosx.set.changelogs.first)
        let page = #"""
            <h2>Version 2.10</h2>
            <h3>Version 2.10.3 &#8211; Released 2 November 2026</h3>
            <ul><li>MacOS 27 compatibility and minor problems fixed.</li></ul>
            <h3>Version 2.10.0 &#8211; Released 31 August 2026</h3>
            <ul><li><strong>Custom Backgrounds:</strong> Use custom background images or patterns.</li></ul>
            <h2>Version 2.3</h2>
            <h4>Version 2.3.4 &#8211; Released 3 April 2024</h4>
            <ul><li>Compatibility problems fixed.</li></ul>
            """#

        let entries = try #require(ChangelogExtractor.extract(from: page, using: recipe)).entries

        #expect(entries.map(\.version) == ["2.10.3", "2.10.0", "2.3.4"])
        #expect(entries.first?.date == "2 November 2026")
        #expect(entries.first?.items == ["MacOS 27 compatibility and minor problems fixed."])
        #expect(entries[1].items == ["Custom Backgrounds: Use custom background images or patterns."])
    }
}
