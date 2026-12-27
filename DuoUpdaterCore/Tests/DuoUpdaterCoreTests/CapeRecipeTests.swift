import Foundation
import Testing
@testable import DuoUpdaterCore

@Suite struct CapeRecipeTests {
    private let bundleID = "so.cape.app"

    // The thin builds deliberately precede the universal ZIP. The first
    // occurrence of "sha256" in the document belongs to neither arm nor fat.
    private let manifest = #"""
        {
          "variants": {
            "x86_64": {
              "url": "https://cdn.cape.so/mac/Cape-0.3.13-x86_64.zip",
              "sha256": "26cc25a748d4b3afe1bfa0164134963cfc4610d1758cc7a4792fe60c83380302"
            },
            "arm64": {
              "url": "https://cdn.cape.so/mac/Cape-0.3.13-arm64.zip",
              "sha256": "f693d7ed1a864bbb798e803006b2e05b267e3c5a1a7861ca16a44866ff44ac7e"
            }
          },
          "version": "0.3.13", "minimum_system": "26.0", "date": "2026-12-22T15:52:52Z",
          "url": "https://cdn.cape.so/mac/Cape-0.3.13.zip",
          "sha256": "4f7ea0a6fb1bc0500dce4bd29a3802e7209973356da45a61d90cf75dad2866be"
        }
        """#

    private func app(at path: URL, version: String = "0.3.11", channel: ReleaseChannel = .stable) -> InstalledApp {
        InstalledApp(
            name: "Cape", bundleID: bundleID, shortVersion: version, buildVersion: version,
            path: path, isMASApp: false, sparkleFeedURL: nil, releaseChannel: channel)
    }

    @Test func enumeratesEveryArchiveWithItsOwnDigest() async throws {
        let server = try RecipeVerificationTests.StubServer(body: manifest)
        defer { server.stop() }
        let source = VendorProbeSource(hostOSVersion: "26.0")
        let recipes = VendorProbeRegistry.recipes.filter { $0.bundleID == bundleID }
        #expect(Set(recipes.map(\.recipeID)) == [
            "vendor:so.cape.app:stable:universal",
            "vendor:so.cape.app:stable:arm64",
            "vendor:so.cape.app:stable:x86_64",
        ])
        for (variant, suffix, digest) in [
            ("universal", "", "4f7ea0a6fb1bc0500dce4bd29a3802e7209973356da45a61d90cf75dad2866be"),
            ("arm64", "-arm64", "f693d7ed1a864bbb798e803006b2e05b267e3c5a1a7861ca16a44866ff44ac7e"),
            ("x86_64", "-x86_64", "26cc25a748d4b3afe1bfa0164134963cfc4610d1758cc7a4792fe60c83380302"),
        ] {
            let recipe = try #require(recipes.first { $0.variant == variant })
            let outcome = await source.probeDiagnostic(recipe.with(url: server.url))
            let offer = try #require(outcome.remote)
            #expect(offer.shortVersion == "0.3.13")
            #expect(offer.downloadURL?.absoluteString == "https://cdn.cape.so/mac/Cape-0.3.13\(suffix).zip")
            #expect(offer.expectedSHA256 == digest)
            #expect(offer.vendorInstallerKind == .zip)
            #expect(offer.requiresExactPackageVersion)
            #expect(offer.publishedAt == ISO8601DateFormatter().date(from: "2026-12-22T15:52:52Z"))
        }
    }

    @Test func keepsTheInstalledBuildAndRequiresReadableSlicesForOneClick() async throws {
        let server = try RecipeVerificationTests.StubServer(body: manifest)
        defer { server.stop() }
        let source = VendorProbeSource(
            recipes: so_cape_app.set.probes.map { $0.with(url: server.url) }, hostOSVersion: "26.0")
        let dir = try DigestOnlyInstallTests.scratch("cape-build")
        defer { try? FileManager.default.removeItem(at: dir) }
        let path = dir.appending(path: "Cape.app")
        let bin = path.appending(path: "Contents/MacOS/cape")
        try FileManager.default.createDirectory(at: bin.deletingLastPathComponent(), withIntermediateDirectories: true)
        let arm = Data([0xcf, 0xfa, 0xed, 0xfe, 0x0c, 0, 0, 1, 0, 0, 0, 0])
        let intel = Data([0xcf, 0xfa, 0xed, 0xfe, 7, 0, 0, 1, 3, 0, 0, 0])
        var fat = Data([0xca, 0xfe, 0xba, 0xbe, 0, 0, 0, 2])
        for offset in [UInt8(48), 60] {
            fat.append(Data(repeating: 0, count: 11))
            fat.append(offset)
            fat.append(Data(repeating: 0, count: 8))
        }
        try (fat + arm + intel).write(to: bin)
        let old = app(at: path)
        let universal = try #require(try await source.latestVersion(for: old))
        #expect(universal.downloadURL?.lastPathComponent == "Cape-0.3.13.zip")
        #expect(UpdateChecker.evaluate(installed: old, remote: universal) == .updateAvailable(latest: "0.3.13"))
        #expect(UpdateChecker.evaluate(installed: app(at: path, version: "0.3.13"), remote: universal) == .upToDate)
        let beta = await source.probeDiagnostic(for: app(at: path, channel: .beta))
        #expect(beta == nil)

        let payload = dir.appending(path: "Staged.app")
        let contents = payload.appending(path: "Contents")
        let executable = contents.appending(path: "MacOS/cape")
        try FileManager.default.createDirectory(at: contents.appending(path: "MacOS"), withIntermediateDirectories: true)
        let info = ["CFBundleIdentifier": bundleID, "CFBundleShortVersionString": "0.3.13", "CFBundleVersion": "0.3.13"]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            .write(to: contents.appending(path: "Info.plist"))
        func verify() throws {
            try VendorInstaller.verifyOfferedPackage(
                app: payload, remote: universal, expectedBundleID: bundleID, installedApp: path)
        }
        try arm.write(to: executable)
        do {
            try verify()
            Issue.record("Accepted a thin package under a universal URL")
        } catch VendorInstaller.InstallError.packageEditionMismatch {}
        try (fat + arm + intel).write(to: executable)
        try verify()
        try arm.write(to: bin)
        do {
            try verify()
            Issue.record("Accepted an offer for the previous architecture")
        } catch VendorInstaller.InstallError.packageEditionMismatch {}
        let thin = try #require(try await source.latestVersion(for: old))
        #expect(thin.downloadURL?.lastPathComponent == "Cape-0.3.13-arm64.zip")
        try intel.write(to: bin)
        let translated = try #require(await source.probeDiagnostic(for: old))
        #expect(translated.recipeID == "vendor:so.cape.app:stable:x86_64")
        #expect(translated.remote?.requiresManualInstaller == !HostArch.canRunIntelBuilds)

        try Data().write(to: bin)
        let unknown = try #require(try await source.latestVersion(for: old))
        #expect(unknown.shortVersion == "0.3.13")
        #expect(unknown.downloadURL?.absoluteString == "https://cape.so/download")
        #expect(unknown.requiresManualInstaller)
        #expect(unknown.vendorInstallerKind == nil)
        #expect(unknown.expectedSHA256 == nil)

        let stale = try await DigestOnlyInstallTests.makeApp(
            at: dir.appending(path: "Stale.app"), bundleID: bundleID,
            version: "0.3.11", build: "0.3.11", signing: .sealed(identifier: nil))
        do {
            try VendorInstaller.verifyOfferedPackageVersion(app: stale, remote: universal, expectedBundleID: bundleID)
            Issue.record("Accepted an older signed Cape package")
        } catch VendorInstaller.InstallError.packageVersionMismatch(let expected, let downloaded) {
            #expect(expected.marketing == "0.3.13")
            #expect(downloaded.marketing == "0.3.11")
        }
    }

    @Test func rejectsMismatchedPackagesAndFollowsTheManifestOSFloor() async throws {
        let recipe = try #require(so_cape_app.set.probes.first { $0.variant == "arm64" })
        func probe(_ body: String, on os: String = "26.0") async throws -> ProbeOutcome {
            let server = try RecipeVerificationTests.StubServer(body: body)
            defer { server.stop() }
            return await VendorProbeSource(hostOSVersion: os).probeDiagnostic(recipe.with(url: server.url))
        }
        for (before, after) in [
            ("Cape-0.3.13-arm64.zip", "Cape-0.3.11-arm64.zip"),
            ("Cape-0.3.13-arm64.zip", "Cape-0.3.13-x86_64.zip"),
            ("https://cdn.cape.so", "https://cdn.cape.so.example"),
            ("f693d7ed", "short"),
            (#""arm64":"#, #""another":"#),
            ("minimum_system", "old_minimum_system"),
            ("26.0", "unknown"),
            ("0.3.13", "0.3.14-beta.1"),
        ] {
            let outcome = try await probe(manifest.replacingOccurrences(of: before, with: after))
            #expect(outcome.remote == nil, "accepted \(after)")
        }
        for (minimum, host) in [("26.0", "15.7"), ("27.1", "26.0")] {
            let outcome = try await probe(manifest.replacingOccurrences(of: "26.0", with: minimum), on: host)
            guard case .outsideVendorOSWindow(let refusal, _) = outcome.failure else {
                Issue.record("Expected a minimum OS refusal on \(host)")
                continue
            }
            #expect(refusal.bound == .floor(minimum: minimum))
            #expect(refusal.version == "0.3.13")
        }
    }

    @Test func extractsFullSectionsWithoutRepeatingHighlights() throws {
        let page = #"""
            <article><a><time dateTime="2026-12-22">December 22, 2026</time></a><span class="build">0.3.13</span>
            <ul><li class="highlight">Fonts</li></ul>
            <section id="fonts"><h3>Fonts<span>1</span></h3><ul><li>Font &amp; style</li></ul></section>
            <section><h3>Fixes<span>1</span></h3><ul><li>Image zoom</li></ul></section></article>
            <article><a><time dateTime="2026-12-21">December 21</time></a><span>0.3.11</span></article>
            <article><a><time dateTime="2026-12-09">December 9</time></a><span>0.1.0</span>
            <section><ul><li>First release</li></ul></section></article>
            """#
        let recipe = try #require(ChangelogRecipeRegistry.recipe(forBundleID: bundleID, channel: .stable))
        let notes = try #require(ChangelogExtractor.extract(from: page, using: recipe))
        #expect(notes.entries.map(\.version) == ["0.3.13", "0.1.0"])
        #expect(notes.entries.map(\.date) == ["2026-12-22", "2026-12-09"])
        #expect(notes.entries.first?.content == [
            .heading("Fonts"), .note("Font & style"), .heading("Fixes"), .note("Image zoom"),
        ])
        #expect(notes.entries.last?.items == ["First release"])
    }
}
