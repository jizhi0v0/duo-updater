import Foundation
import Testing

@testable import DuoUpdaterCore

@Suite struct MusicReleaseTests {
    @Test func musicFreeBetaCanSeeItsStableSuccessorWithoutInstalling() throws {
        let id = "fun.upup.musicfree"
        let rules = GitHubReleaseRegistry.rules.filter { $0.bundleID == id }
        let stable = try #require(rules.first { $0.channel == .stable })
        let preview = try #require(rules.first { $0.channel == .beta })
        let beta = "1.0.0-beta.4"
        #expect(ReleaseChannel.detect(
            name: "MusicFree", bundleID: id, keystoneChannel: nil, version: beta) == .beta)
        #expect(VendorProbeRecipe.extractVersion(from: "v" + beta, pattern: stable.versionPattern) == nil)
        #expect(VendorProbeRecipe.extractVersion(from: "v" + beta, pattern: preview.versionPattern) == beta)
        #expect(VendorProbeRecipe.extractVersion(from: "v1.0.1", pattern: preview.versionPattern) == "1.0.1")
        #expect(preview.installAssetPattern == nil)
        #expect(preview.installerKind == nil)
    }

    @Test func yesPlayMusicOnlyNotifiesElectronUsersAboutTheFlutterRewrite() throws {
        let rule = try #require(GitHubReleaseRegistry.rules.first { $0.bundleID == "com.electron.yesplaymusic" })
        #expect(VendorProbeRecipe.extractVersion(from: "v3.1.1", pattern: rule.versionPattern) == "3.1.1")
        #expect(VendorProbeRecipe.extractVersion(from: "v2.0.0-alpha-1", pattern: rule.versionPattern) == nil)
        #expect(rule.installAssetPattern == nil)
        #expect(rule.installerKind == nil)
        #expect(!GitHubReleaseRegistry.rules.contains { $0.bundleID == "app.r3play" })
    }

    @Test func musicReleaseNotesFollowTheSelectedTrack() throws {
        func versions(_ id: String, _ channel: ReleaseChannel, _ body: String) throws -> [String] {
            let recipe = try #require(ChangelogRecipeRegistry.recipe(forBundleID: id, channel: channel))
            let log = try #require(ChangelogService.parse(recipe, body: body))
            return log.entries.map(\.version)
        }
        let yesPlayMusic = """
        [
          {"tag_name":"v3.1.1","draft":false,"prerelease":false,"body":"- Flutter"},
          {"tag_name":"v0.4.11","draft":false,"prerelease":false,"body":"- Electron"}
        ]
        """
        let musicFree = """
        [
          {"tag_name":"v1.0.1","draft":false,"prerelease":false,"body":"- Stable"},
          {"tag_name":"v1.0.0-beta.4","draft":false,"prerelease":true,"body":"- Beta"}
        ]
        """
        #expect(try versions("com.0xtangerine.yesplaymusic", .stable, yesPlayMusic) == ["3.1.1"])
        #expect(try versions("com.electron.yesplaymusic", .stable, yesPlayMusic) == ["3.1.1"])
        #expect(try versions("fun.upup.musicfree", .stable, musicFree) == ["1.0.1"])
        #expect(try versions("fun.upup.musicfree", .beta, musicFree) == ["1.0.1", "1.0.0-beta.4"])
    }
}
