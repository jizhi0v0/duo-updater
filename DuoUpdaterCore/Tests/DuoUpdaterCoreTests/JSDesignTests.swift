import Foundation
import Testing
@testable import DuoUpdaterCore

struct JSDesignTests {
    @Test func runtimeAssignmentsSeparateBuildsWithTheSameMetadata() {
        let stable = #"\nif (false) {} else {\n  feedURL = "http://ds.js.design/assets/download/";\n}"#
        let beta = #"\nvar FEED_URL = exports.FEED_URL = "http://ds.js.design/assets/download/beta";\n// export const FEED_URL = "http://ds.js.design/assets/download/";"#
        let other = #"\n// feedURL = "http://ds.js.design/assets/download/";\nfeedURL = "https://private.example/";"#
        #expect(js_design.channel(in: Data(other.utf8)) == .undetermined)
        #expect(js_design.channel(in: Data(beta.replacingOccurrences(of: "var FEED", with: "// var FEED").utf8)) == .undetermined)
        #expect(js_design.channel(in: Data(stable.utf8)) == .stable)
        #expect(js_design.channel(in: Data(beta.utf8)) == .beta)
        #expect(js_design.channel(in: Data((stable + beta).utf8)) == .undetermined)
        #expect(js_design.channel(in: Data()) == .undetermined)
    }

    @Test func betaTakesTheUniversalDMGHashInsteadOfTheZIP() throws {
        let beta = try #require(js_design.set.probes.first { $0.channel == .beta })
        let digest = String(repeating: "B", count: 86) + "=="
        let feed = """
            version: 2.0.2
            files:
              - url: 即时设计 Mac-Universal 版（Beta）.zip
                sha512: \(String(repeating: "A", count: 86))==
              - url: 即时设计 Mac-Universal 版（Beta）.dmg
                sha512: \(digest)
            """
        #expect(VendorProbeRecipe.extractVersion(from: feed, pattern: beta.versionPattern) == "2.0.2")
        guard case let .bodyPatternRelative(file, base) = beta.install?.urlSource else {
            Issue.record("Expected a manifest-relative DMG")
            return
        }
        #expect(base.absoluteString == "https://download.js.design/assets/download/beta/")
        #expect(VendorProbeRecipe.extractVersion(from: feed, pattern: file) == "即时设计 Mac-Universal 版（Beta）.dmg")
        #expect(VendorProbeRecipe.extractVersion(
            from: feed.replacingOccurrences(of: digest, with: ""), pattern: file) == nil)
        let pattern = try #require(beta.install?.checksumPattern)
        #expect(VendorProbeRecipe.extractVersion(from: feed, pattern: pattern) == digest)
        #expect(VendorProbeRecipe.extractVersion(
            from: feed.replacingOccurrences(of: "（Beta）", with: ""), pattern: pattern) == nil)
    }
}
