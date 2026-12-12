import Foundation
import Testing
@testable import DuoUpdaterCore

struct MuMuAndClashPartyTests {
    @Test func playerUsesItsOwnArchiveAndDecodedNotes() throws {
        let set = com_netease_mumu_nemux.set
        let probe = try #require(set.probes.first)
        let body = #"""
            {"items":[{"releaseNote":"- \u65b0\u589e F9\n- Fixed","version":"1.10.10","downloadLink":"https://a11.gdl.netease.com/MuMuPlayer_1.10.10_default.tar.gz","name":"player"}]}
            """#
        #expect(VendorProbeRecipe.extractVersion(from: body, pattern: probe.versionPattern) == "1.10.10")
        for (initial, changed) in [("1.10.10_default", "1.10.7_default"), ("default", "global"), ("player", "helper")] {
            #expect(VendorProbeRecipe.extractVersion(
                from: body.replacingOccurrences(of: initial, with: changed), pattern: probe.versionPattern) == nil)
        }
        let recipe = try #require(set.changelogs.first)
        let entry = try #require(ChangelogExtractor.extract(from: body, using: recipe)?.entries.first)
        #expect(entry.items == ["新增 F9", "Fixed"])
        let reordered = #"""
            {"items":[{"name":"player","downloadLink":"https://a11.gdl.netease.com/MuMuPlayer_1.10.10_default.tar.gz","size":123,"version":"1.10.10","releaseNote":"- Fixed"}]}
            """#
        #expect(VendorProbeRecipe.extractVersion(from: reordered, pattern: probe.versionPattern) == "1.10.10")
        #expect(ChangelogExtractor.extract(from: reordered, using: recipe)?.entries.first?.items == ["Fixed"])
        let split = reordered.replacingOccurrences(of: #""size":123"#, with: #""size":123},{"name":"helper""#)
        #expect(VendorProbeRecipe.extractVersion(from: split, pattern: probe.versionPattern) == nil)
        #expect(ChangelogExtractor.extract(from: split, using: recipe)?.entries.first == nil)
    }

    @Test func rollingDevelopmentBuildIsNotReplacedWithItsBaseRelease() async throws {
        let rule = try #require(party_mihomo_app.set.githubRules.first)
        let version = "2.0.5-d1207.8ca2886"
        func detect(_ id: String, _ value: String) -> ReleaseChannel {
            ReleaseChannel.detect(name: "Clash Party", bundleID: id, keystoneChannel: nil, version: value)
        }
        #expect(detect(rule.bundleID, "2.0.5") == .stable)
        #expect(detect("com.example.app", version) == .stable)
        let app = InstalledApp(
            name: "Clash Party", bundleID: rule.bundleID, shortVersion: version, buildVersion: version,
            path: URL(fileURLWithPath: "/Applications/Clash Party.app"),
            isMASApp: false, sparkleFeedURL: nil, releaseChannel: detect(rule.bundleID, version))
        #expect(app.releaseChannel == .dev)
        #expect(try await GitHubReleasesSource(rules: [rule]).latestVersion(for: app) == nil)
    }

    @Test func clashPartyAcceptsOnlyTheNativeCurrentMacPackage() throws {
        let rule = try #require(party_mihomo_app.set.githubRules.first)
        for tag in ["v1.9.2", "v2.0.5", "v3.0"] {
            #expect(VendorProbeRecipe.extractVersion(from: tag, pattern: rule.versionPattern) == String(tag.dropFirst()))
        }
        for tag in ["dev", "v2.0.5-d1207.8ca2886", "v3.0-rc1"] {
            #expect(VendorProbeRecipe.extractVersion(from: tag, pattern: rule.versionPattern) == nil)
        }
        let pattern = try #require(rule.installAssetPattern)
        let asset = "clash-party-macos-2.0.5-arm64.pkg"
        #expect(asset.range(of: pattern, options: .regularExpression) != nil)
        for other in [asset + ".sha256", "clash-party-catalina-2.0.5-arm64.pkg",
                      "mihomo-party-macos-2.0.5-arm64.pkg", "clash-party-macos-2.0.5-x64.pkg"] {
            #expect(other.range(of: pattern, options: .regularExpression) == nil)
        }
    }
}
