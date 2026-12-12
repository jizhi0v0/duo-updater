import Foundation
import Testing
@testable import DuoUpdaterCore

struct CNNetworkReleaseTests {
    @Test(arguments: ["2002", "2003"])
    func clashMiBuildSurvivesScanningAndRecovery(_ build: String) throws {
        let app = TestScratch.directory("clashmi").appendingPathComponent("Clash Mi.app")
        let contents = app.appendingPathComponent("Contents")
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        let info = [
            "CFBundleIdentifier": "com.nebula.clashmi", "CFBundleName": "Clash Mi",
            "CFBundlePackageType": "APPL", "CFBundleShortVersionString": "1.0.34", "CFBundleVersion": build,
        ]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            .write(to: contents.appendingPathComponent("Info.plist"))
        let scanner = AppScanner(testflight: TestFlightInventory(macRows: []), channelBinding: { _, _, _, _ in nil })
        let expected = "1.0.34." + build
        #expect(scanner.readApp(at: app)?.shortVersion == expected)
        #expect(InstallJournal.versions(at: app).marketing == expected)
        #expect(RelaunchRecheck.read(app)?.side.marketing == expected)
        let receipt = contents.appendingPathComponent("_MASReceipt/receipt")
        try FileManager.default.createDirectory(at: receipt.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data().write(to: receipt)
        #expect(StagedRelaunch.diskVersionSide(app).marketing == "1.0.34")
    }

    @Test(arguments: [
        ("com.nebula.clashmi", "v1.0.34.2002", "v1.0.33.1905"),
        ("2dust.v2rayN", "8.0.4", "7.25.6"),
    ])
    func previewHistoryIncludesStableGraduationsOnlyInThatDirection(
        bundleID: String, preview: String, stable: String
    ) throws {
        let feed = """
        [
          {"tag_name":"\(preview)","prerelease":true,"draft":false,"published_at":"2026-12-10T08:00:00Z","body":"* Preview notes"},
          {"tag_name":"\(stable)","prerelease":false,"draft":false,"published_at":"2026-12-09T08:00:00Z","body":"* Stable notes"}
        ]
        """
        let regular = try #require(ChangelogRecipeRegistry.recipe(forBundleID: bundleID, channel: .stable))
        let beta = try #require(ChangelogRecipeRegistry.recipe(forBundleID: bundleID, channel: .beta))
        #expect(ChangelogService.parse(regular, body: feed)?.entries.count == 1)
        #expect(ChangelogService.parse(beta, body: feed)?.entries.count == 2)
    }
}
