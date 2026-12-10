import Foundation
import Testing
@testable import DuoUpdaterCore

struct ScreenStudioRecipeTests {
    @Test func detectsTracksAndRejectsMismatchedOrSiblingDownloads() throws {
        let family = com_timpler_screenstudio.set
        let stable = try #require(family.probes.first { $0.channel == .stable })
        let beta = try #require(family.probes.first { $0.channel == .beta })
        let body = """
        <a href="https://screenstudioassets.com/native/releases/5.0.1-312/Screen%20Studio%20Beta%205.0.1-900.dmg" download="">
        <a href="https://screenstudioassets.com/releases/4.2.1-5116/Screen%20Studio%204.2.1-5116%20Intel.dmg" download="">
        <a href="https://screenstudioassets.com/releases/4.2.1-5116/Screen%20Studio%204.2.1-5116%20Apple%20Silicon.dmg" download="">
        <a href="https://screenstudioassets.com/native/releases/5.0.1-311/Screen%20Studio%20Beta%205.0.1-311.dmg" download="">
        """
        #expect(VendorProbeRecipe.extractVersion(from: body, pattern: stable.versionPattern) == "4.2.1-5116")
        #expect(VendorProbeRecipe.extractVersion(from: body, pattern: beta.versionPattern) == "5.0.1-311")
        #expect(ReleaseChannel.detect(name: "Screen Studio Beta", bundleID: beta.bundleID,
                                      keystoneChannel: nil, version: "5.0.1-310", bundleFileName: "Renamed.app") == .beta)
        #expect(ReleaseChannel.detect(name: "Screen Studio", bundleID: stable.bundleID,
                                      keystoneChannel: nil, version: "4.2.1-5116") == .stable)
        #expect(VersionComparator.isNewer("5.0.1-311", than: "5.0.1-310"))
        #expect(!beta.runs(onOS: "26.0", arch: .arm64))
        #expect(beta.runs(onOS: "27.0", arch: .arm64))
        #expect(ChangelogRecipeRegistry.recipe(forBundleID: beta.bundleID, channel: .beta) == nil)
    }

    @Test func extractsElectronNotes() throws {
        let recipe = try #require(com_timpler_screenstudio.set.changelogs.first)
        let html = """
        <article class="release"><header class="head"><h2 class="version">4.2.1</h2><p class="date"><span>Tuesday, December 1, 2026</span><span>1 week ago</span></p></header>
        <h3>Quality-of-life improvements</h3><section><div><ul><li>Share and manage team presets.</li></ul></div></section></article>
        """
        let notes = try #require(ChangelogExtractor.extract(from: html, using: recipe))
        #expect(notes.entries.first?.version == "4.2.1")
        #expect(notes.entries.count == 1)
    }
}
