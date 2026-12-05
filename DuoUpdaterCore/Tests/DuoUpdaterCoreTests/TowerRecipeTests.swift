import Foundation
import Testing
@testable import DuoUpdaterCore

struct TowerRecipeTests {
    @Test func routesOnlyThePublicTracks() {
        let tower = com_fournova_Tower3.self
        let stable = ResolvedChannel(channel: .stable, feedOverride: tower.stableFeed)
        #expect(tower.resolve(preference: nil) == stable)
        #expect(tower.resolve(preference: "stable") == stable)
        #expect(tower.resolve(preference: "beta") == ResolvedChannel(channel: .beta, feedOverride: tower.betaFeed))
        #expect(tower.resolve(preference: "private") == ResolvedChannel(channel: .undetermined))
        #expect(tower.resolve(preference: 1) == ResolvedChannel(channel: .undetermined))
        #expect(tower.resolveCurrent(declaredFeed: "https://example.com/appcast.xml", hasBundle: true) == nil)
        #expect(ChangelogRecipeRegistry.recipe(forBundleID: tower.bundleID, channel: .undetermined) == nil)
    }

    @Test func historyPreservesBuildsWithTheSameVersionAndSectionBoundaries() throws {
        let recipe = try #require(ChangelogRecipeRegistry.recipe(
            forBundleID: com_fournova_Tower3.bundleID, channel: .beta))
        let page = """
        <h2>18.5 (568)</h2>
        <ul class="list-group">
          <li></li>
          <li>### Improved</li>
          <li>An error message now gives the reason.</li>
          <li>## Fixed</li>
          <li>Restored the `gittower` link.</li>
        </ul>
        <h2>18.5 (567)</h2>
        <ul class="list-group">
          <li>### New</li>
          <li>Added support for new Git hosting services.</li>
        </ul>
        """
        let changelog = try #require(ChangelogExtractor.extract(from: page, using: recipe))
        #expect(changelog.entries.map(\.version) == ["18.5", "18.5"])
        #expect(changelog.entries.map(\.title) == ["18.5 (568)", "18.5 (567)"])
        #expect(changelog.entries.first?.content == [
            .heading("Improved"), .note("An error message now gives the reason."),
            .heading("Fixed"), .note("Restored the gittower link."),
        ])
    }
}
