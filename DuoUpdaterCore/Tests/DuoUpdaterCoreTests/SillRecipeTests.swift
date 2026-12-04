import Foundation
import Testing
@testable import DuoUpdaterCore

@Suite struct SillRecipeTests {
    @Test func installedChannelUsesMarkerOrKnownHistoricalStableBuild() {
        let bundleID = me_saffer_sill_mac.bundleID
        func resolve(_ version: String, _ build: String, marker: String? = nil) -> ReleaseChannel? {
            var fields = ["CFBundleShortVersionString": version, "CFBundleVersion": build]
            fields["SillChannel"] = marker
            return ChannelBinding.resolve(bundleID: bundleID, bundleStrings: fields)?.channel
        }
        #expect(resolve("0.6.0", "1276") == .stable)
        #expect(resolve("0.6.0", "1277") == .undetermined)
        #expect(resolve("0.6.2", "1612") == .stable)
        #expect(resolve("0.6.3", "1938", marker: "nightly") == .nightly)
        #expect(resolve("0.6.3", "1938", marker: "another") == .undetermined)
        #expect(resolve("0.6.3", "", marker: "nightly") == .undetermined)
    }

    @Test func verifiesTheRealNightlyManifestAndRejectsChangesToItsFields() {
        let manifest = """
        Sill nightly 1
        version 0.6.3
        build 1938
        commit 16a7d44230e5c13eaa79fd170a83b90825669885
        asset Sill-nightly.zip
        size 7891124
        sha256 04181c197294c5300d12b278e73de0954f04e98da301aec9ab80fa0c198ec938
        cdhash arm64 1f885227a91e3a71f57052b9a60029f5cf0e4d2d
        cdhash x86_64 0869bb6fc43b31a6846808fabbc898f2afae096c
        signed 2026-11-30T09:50:44Z
        key 3e6d90f4
        signature snMJbf1VTjyMPo7GTFLN9a0toneI8viK4YmQMZQjrVdVWL7Y39bUqCgm+2lW5TQka4XTKa5HmNnwg4YO0j5BAA==

        """
        #expect(me_saffer_sill_mac.verifiedNightlyVersion(from: manifest)
            == VersionSide(marketing: "0.6.3", build: "1938"))
        for (original, changed) in [
            ("build 1938", "build 1939"),
            ("04181c19", "14181c19"),
            ("Sill nightly 1", "Sill update 1"),
            ("Sill-nightly.zip", "Sill.zip"),
        ] {
            #expect(me_saffer_sill_mac.verifiedNightlyVersion(
                from: manifest.replacingOccurrences(of: original, with: changed)) == nil)
        }
        #expect(me_saffer_sill_mac.verifiedNightlyVersion(from: manifest + "build 9999\n") == nil)
    }

    @Test(arguments: [
        ("0.6.3", "1754", true),
        ("0.6.3", "1938", false),
        ("0.6.2", "2000", true),
        ("0.6.4", "1900", false),
    ])
    func nightlyUsesBuildOnlyToBreakAMarketingVersionTie(version: String, build: String, expectsUpdate: Bool) {
        let app = InstalledApp(name: "Sill", bundleID: me_saffer_sill_mac.bundleID,
                               shortVersion: version, buildVersion: build,
                               path: URL(fileURLWithPath: "/Applications/Sill.app"), isMASApp: false,
                               sparkleFeedURL: nil, releaseChannel: .nightly)
        let remote = RemoteVersion(shortVersion: "0.6.3", version: "1938", downloadURL: nil, sourceName: "Vendor")
        #expect(UpdateChecker.evaluate(installed: app, remote: remote)
            == (expectsUpdate ? .updateAvailable(latest: "0.6.3 (1938)") : .upToDate))
    }

    @Test func nightlyNotesUseTheCurrentBuildDateAndThePRSection() throws {
        let html = """
        <p><strong>Newest: Sill for Mac 0.6.3 (1938), 2026-11-30, from <a href="https://github.com/Saffsanity/sill/commit/16a7d44"><code>16a7d44</code></a></strong></p>
        <table><tr><td>Sill-nightly.zip</td></tr></table>
        <h3>Merged into main since Sill 0.6.2 (19 pull requests)</h3>
        <ul>
        <li>Open Apps on the Virtual Desktop: an app picked from the Apps list opens there</li>
        </ul>
        <p><strong>Earlier nightlies on this page</strong></p>
        <ul><li>2026-11-25, 22ab5a3</li></ul>
        """
        let recipe = try #require(ChangelogRecipeRegistry.recipe(
            forBundleID: me_saffer_sill_mac.bundleID, channel: .nightly))
        let entry = try #require(ChangelogExtractor.extract(from: html, using: recipe)?.entries.first)
        #expect(entry.version == "0.6.3 (1938)")
        #expect(entry.date == "2026-11-30")
        #expect(entry.items == ["Open Apps on the Virtual Desktop: an app picked from the Apps list opens there"])
        #expect(entry.content.first == .heading("Merged into main since Sill 0.6.2 (19 pull requests)"))
    }

    @Test func stableNotesSelectTheStableHistoryAndIgnoreTheRollingPrerelease() throws {
        let recipe = try #require(ChangelogRecipeRegistry.recipe(
            forBundleID: me_saffer_sill_mac.bundleID, channel: .stable))
        let body = """
        [
          {"tag_name":"nightly","prerelease":true,"draft":false,"body":"Changes on main"},
          {"tag_name":"v0.6.2","prerelease":false,"draft":false,"published_at":"2026-11-16T08:01:37Z",
           "body":"Sill for Mac can now update itself."}
        ]
        """
        let entries = try #require(ChangelogService.parse(recipe, body: body)?.entries)
        #expect(entries.map(\.version) == ["0.6.2"])
        #expect(ChangelogRecipeRegistry.recipe(
            forBundleID: me_saffer_sill_mac.bundleID, channel: .undetermined) == nil)
    }
}
