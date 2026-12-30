import Foundation
import Testing

@testable import DuoUpdaterCore

struct AwesomeMacDirectReleaseTests {
    @Test(arguments: [
        ("com.nkshub.macpad", "v0.2.2", "MacPad-0.2.2-arm64-f5e3ad69aa15.zip", "MacPad-0.2.2-x86_64-f5e3ad69aa15.zip"),
        ("com.deeflect.typeset", "v1.1.1", "Typeset-1.1.1.dmg", "Typeset-1.1.1-rc.dmg"),
        ("com.apoorvdarshan.coincide", "v0.1.6", "Coincide-0.1.6.dmg", "Coincide.dmg"),
        ("glass.kagerou.rilmazafone", "v2.11.0", "Rilmazafone-2.11.0.dmg", "Rilmazafone-2.11.0-b9-dSYMs.zip"),
        ("glass.kagerou.rilmazafone", "1.0", "Rilmazafone-1.0.dmg", "Rilmazafone-1.0-beta.dmg"),
        ("com.greycorelabs.pesty", "v1.4.0", "Pesty-1.4.0.dmg", "Pesty-1.4.0-debug.dmg"),
        ("de.leonschwahn.ainnotator", "v0.2.0", "AInnotator.dmg", "AInnotator-preview.dmg"),
        ("click.ciromaciel.screenshots", "v0.3.6", "Screenshots-0.3.6-macos.dmg", "Screenshots-0.3.6.dmg"),
        ("studio.nazaroff.timbre", "v1.1.0", "Timbre-1.1.0.dmg", "Timbre.dmg"),
        ("com.livetranslator.app", "v0.2.4", "LiveTranslator-v0.2.4-macOS.dmg", "LiveTranslator-v0.2.4-iOS.zip"),
        ("dev.fob.app", "v0.17.5", "fob-0.17.5.zip", "fob-0.17.5.zip.sha256"),
        ("studio.nazaroff.thrum", "v1.1.4", "Thrum.dmg", "SHA256SUMS.txt"),
        ("com.alexpo.typecue", "v0.1.1", "TypeCue.dmg", "TypeCue-demo.mp4"),
        ("com.yummyorange.app", "v1.0.14", "YummyOrange.dmg", "YummyOrange-preview.dmg"),
        ("dev.tranminhkhoi.satf", "v1.3.1", "SATF-1.3.1.dmg", "SATF-Setup-1.3.1.exe"),
        ("nl.carpefuturum.autowindow", "v0.2.0", "AutoWindow-0.2.0.zip", "AutoWindow-0.2.0-beta.zip"),
        ("com.attila-krb.Bar27", "v0.2.1", "Bar27-0.2.1.zip", "Bar27-0.2.1.dmg"),
        ("com.joshlin.itspaint", "v0.25.0", "ItsPaint-0.25.0.dmg", "ItsPaint-0.25.0.zip"),
        ("com.cleanzo.app", "v0.7.1", "cleanzo-0.7.1-arm64.dmg", "cleanzo-0.7.1-amd64.dmg"),
        ("com.echovic.curlgo", "v0.2.2", "curlgo-0.2.2-arm64.dmg", "curlgo-0.2.2-darwin-arm64.tar.gz"),
    ])
    func selectsStableArchive(bundleID: String, tag: String, archive: String, other: String) throws {
        let rule = try #require(GitHubReleaseRegistry.rules.first { $0.bundleID == bundleID && $0.channel == .stable })
        let pattern = try #require(rule.installAssetPattern)
        #expect(VendorProbeRecipe.extractVersion(from: tag, pattern: rule.versionPattern) == String(tag.drop(while: { $0 == "v" })))
        #expect(VendorProbeRecipe.extractVersion(from: tag + "-rc.1", pattern: rule.versionPattern) == nil)
        let base = try #require(URL(string: "https://github.com/\(rule.slug)/releases/download/\(tag)/"))
        let assets = [other, archive].map { (name: $0, url: base.appendingPathComponent($0), size: nil as Int64?) }
        let selected = GitHubReleaseRule.installableAsset(from: assets, matching: pattern, preferring: .arm64)
        #expect(selected?.url.lastPathComponent == archive)
    }
}
