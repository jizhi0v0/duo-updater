import Foundation
import Testing
@testable import DuoUpdaterCore

@Suite struct FeishuRecipeTests {
    // Projected from the current official ARM64 and Intel website rows.
    private let feed = #"""
    {"versions":{"MacOS":{"download_link":"https://sf3-cn.feishucdn.com/obj/ee-appcenter/99baa201/Feishu-darwin_x64-8.9.13-signed.dmg"},
    "MacOS_m1":{"download_link":"https://sf3-cn.feishucdn.com/obj/ee-appcenter/cdd3e70d/Feishu-darwin_arm64-8.9.13-signed.dmg","version_number":"MacOS-Apple@V8.9.13"}}}
    """#

    @Test func publishedReleaseAndTheSignedPayloadUseTheSameProductVersion() async throws {
        let old = try bundle(id: "com.electron.lark", product: "Feishu", version: "8.9.9")
        let new = try bundle(id: "com.electron.lark", product: "Feishu", version: "8.9.13")
        let scanner = AppScanner(testflight: TestFlightInventory(macRows: []), channelBinding: { _, _, _, _ in nil })
        let installed = try #require(scanner.readApp(at: old))
        let current = try #require(scanner.readApp(at: new))
        #expect(installed.shortVersion == "8.9.9")
        #expect(current.shortVersion == "8.9.13")
        #expect(installed.buildVersion == current.buildVersion)
        #expect(InstallJournal.versions(at: old).marketing == "8.9.9")
        #expect(StagedRelaunch.diskVersionSide(new).marketing == "8.9.13")

        let server = try RecipeVerificationTests.StubServer(body: feed)
        defer { server.stop() }
        let recipe = try #require(com_electron_lark.set.probes.first)
        let source = VendorProbeSource(recipes: [recipe.with(url: server.url)])
        let outcome = await source.probeDiagnostic(for: installed)
        let remote = try #require(outcome?.remote)
        #expect(remote.downloadURL?.lastPathComponent == "Feishu-darwin_arm64-8.9.13-signed.dmg")
        #expect(UpdateChecker.evaluate(installed: installed, remote: remote) == .updateAvailable(latest: "8.9.13"))
        #expect(UpdateChecker.evaluate(installed: current, remote: remote) == .upToDate)
        try VendorInstaller.verifyOfferedPackageVersion(app: new, remote: remote, expectedBundleID: recipe.bundleID)
        #expect(throws: VendorInstaller.InstallError.self) {
            try VendorInstaller.verifyOfferedPackageVersion(app: old, remote: remote, expectedBundleID: recipe.bundleID)
        }
    }

    @Test func theInternationalClientKeepsItsOwnBundleIdentity() throws {
        let app = try bundle(id: "com.larksuite.larkApp", product: "Lark", version: "8.9.13")
        #expect(FeishuBuild.version(in: app, bundleID: "com.larksuite.larkApp") == nil)
        #expect(StagedRelaunch.diskVersionSide(app).marketing == "147.0.7727.149")
    }

    // Both observed Feishu releases and the global Lark release share these
    // Chromium version fields. Their product versions are in the manifest.
    private func bundle(id: String, product: String, version: String) throws -> URL {
        let app = TestScratch.directory("feishu-build").appendingPathComponent("Lark.app")
        let contents = app.appendingPathComponent("Contents")
        let resources = contents.appendingPathComponent("Frameworks/Lark Framework.framework/Resources")
        try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)
        let info = [
            "CFBundleIdentifier": id, "CFBundleName": product, "CFBundlePackageType": "APPL",
            "CFBundleShortVersionString": "147.0.7727.149", "CFBundleVersion": "7727.149",
        ]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            .write(to: contents.appendingPathComponent("Info.plist"))
        let manifest: [String: Any] = ["appIdName": product, "appVersion": version, "isOfficialRelease": true]
        try JSONSerialization.data(withJSONObject: manifest).write(to: resources.appendingPathComponent("manifest.json"))
        return app
    }
}
