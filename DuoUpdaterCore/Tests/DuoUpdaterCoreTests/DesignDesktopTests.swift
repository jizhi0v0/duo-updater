import Foundation
import Testing
@testable import DuoUpdaterCore

struct DesignDesktopTests {
    @Test func masterGoUsesTheMatchingDMGAndDigest() throws {
        let probe = try #require(com_master_electron.set.probes.first)
        let digest = String(repeating: "A", count: 86) + "=="
        let body = """
            version: 1.12.2
            files:
              - url: MasterGo-1.12.2.zip
                sha512: \(String(repeating: "B", count: 86))==
              - url: MasterGo-1.12.2.dmg
                sha512: \(digest)
            """
        #expect(VendorProbeRecipe.extractVersion(from: body, pattern: probe.versionPattern) == "1.12.2")
        let checksum = try #require(probe.install?.checksumPattern)
        #expect(VendorProbeRecipe.extractVersion(
            from: body, pattern: checksum.replacingOccurrences(of: "{version}", with: #"1\.12\.2"#)) == digest)
        for invalid in [body.replacingOccurrences(of: "1.12.2.dmg", with: "1.12.1.dmg"),
                        body.replacingOccurrences(of: digest, with: "invalid")] {
            #expect(VendorProbeRecipe.extractVersion(from: invalid, pattern: probe.versionPattern) == nil)
        }
    }

    @Test func motiffKeepsEachEditionsPackageAndNotesTogether() throws {
        let family = com_Kanyun_Motiff.set
        for (bundleID, prefix, other) in [
            ("com.Kanyun.Motiff", "miaoduo-", "Motiff_"),
            ("com.Motiff.MotiffEng", "Motiff_", "miaoduo-"),
        ] {
            let probe = try #require(family.probes.first { $0.bundleID == bundleID })
            let notes = try #require(family.changelogs.first { $0.bundleID == bundleID })
            let body = #"""
                {"alert":{"alertText":"修复 \"PDF\" 问题"},"currentVersion":{"version":"1.2.4","url":"https://apphub.fbcontent.cn/ape-gallery/app/\#(prefix)1.2.4.dmg"}}
                """#
            #expect(VendorProbeRecipe.extractVersion(from: body, pattern: probe.versionPattern) == "1.2.4")
            for invalid in [body.replacingOccurrences(of: prefix, with: other),
                            body.replacingOccurrences(of: "1.2.4.dmg", with: "1.2.5.dmg")] {
                #expect(VendorProbeRecipe.extractVersion(from: invalid, pattern: probe.versionPattern) == nil)
            }
            let entry = try #require(ChangelogExtractor.extract(from: body, using: notes)?.entries.first)
            #expect(entry.version == "1.2.4")
            #expect(entry.items == [#"修复 "PDF" 问题"#])
        }
    }
}
