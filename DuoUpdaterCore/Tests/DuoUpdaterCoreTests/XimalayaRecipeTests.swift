import Foundation
import Testing
@testable import DuoUpdaterCore

struct XimalayaRecipeTests {
    private let object = "storages/6158-audiofreehighqps/ED/F5/GKwRIJIOgq4tACAAAATZS9cm.dmg"
    private var location: String {
        "https://nativedl.pcdn.xmcdn.com/" + object + "?ct=application/octet-stream&filename=Ximalaya_4.0.15_x64_c_99"
    }

    @Test func officialRedirectBindsTheVersionToTheSameStorageObject() async throws {
        let recipe = try #require(VendorProbeRegistry.recipes.first { $0.bundleID == "com.gemd.iting" })
        let server = try RecipeVerificationTests.StubServer(status: 302, body: "", location: location)
        defer { server.stop() }
        let outcome = await VendorProbeSource(resolvesInstallRedirects: false)
            .probeDiagnostic(recipe.with(url: server.url))
        let remote = try #require(outcome.remote)
        #expect(remote.shortVersion == "4.0.15")
        #expect(remote.downloadURL?.absoluteString == "https://fdfs.xmcdn.com/" + object)
        #expect(remote.vendorInstallerKind == .dmg)

        let dir = try DigestOnlyInstallTests.scratch("ximalaya-version")
        defer { try? FileManager.default.removeItem(at: dir) }
        let stale = try await DigestOnlyInstallTests.makeApp(
            at: dir.appendingPathComponent("Ximalaya.app"), bundleID: recipe.bundleID,
            version: "4.0.14", build: "1784714393", signing: .sealed(identifier: nil))
        do {
            try VendorInstaller.verifyOfferedPackageVersion(app: stale, remote: remote, expectedBundleID: recipe.bundleID)
            Issue.record("Accepted the previous Ximalaya release")
        } catch VendorInstaller.InstallError.packageVersionMismatch(let expected, let downloaded) {
            #expect(expected.marketing == "4.0.15")
            #expect(downloaded.marketing == "4.0.14")
        }
    }

    @Test func rejectsDifferentChannelsAndNonMacObjects() throws {
        let recipe = try #require(com_gemd_iting.set.probes.first)
        for invalid in [
            location.replacingOccurrences(of: "nativedl.pcdn.xmcdn.com", with: "example.org"),
            location.replacingOccurrences(of: ".dmg", with: ".exe"),
            location.replacingOccurrences(of: "_x64_c_99", with: "_x64_c_99_beta"),
        ] {
            #expect(VendorProbeRecipe.extractVersion(from: invalid, pattern: recipe.versionPattern) == nil)
        }
    }
}
