import Foundation
import Testing
@testable import DuoUpdaterCore

struct FoxmailRecipeTests {
    private let bundleID = "com.tencent.Foxmail"
    private let cdn = "https://dl.foxmail.com/foxmail/MacFoxmail/"
    private let signedQuery = "?sign=fixture&t=1796733774"

    @Test func comparesBundleBuildsAndChecksTheSealedPackageVersion() async throws {
        let recipe = try #require(VendorProbeRegistry.recipes.first { $0.bundleID == bundleID })
        #expect(recipe.recipeID == "vendor:com.tencent.Foxmail:stable")
        let server = try RecipeVerificationTests.StubServer(
            status: 302, body: "",
            location: cdn + "Foxmail_for_Mac_1.5.8.95111.dmg" + signedQuery)
        defer { server.stop() }
        let outcome = await VendorProbeSource(resolvesInstallRedirects: false)
            .probeDiagnostic(recipe.with(url: server.url))
        let remote = try #require(outcome.remote, "failure: \(String(describing: outcome.failure))")
        #expect(remote.shortVersion == "1.5.8")
        #expect(remote.version == "95111")
        #expect(remote.downloadURL?.absoluteString == "https://www.foxmail.com/mac/download")
        #expect(remote.vendorInstallerKind == .dmg)
        #expect(remote.requiresExactPackageVersion)

        func app(_ marketing: String, _ build: String) -> InstalledApp {
            InstalledApp(
                name: "Foxmail", bundleID: bundleID, shortVersion: marketing, buildVersion: build,
                path: URL(fileURLWithPath: "/tmp/Foxmail.app"), isMASApp: false, sparkleFeedURL: nil)
        }
        #expect(UpdateChecker.evaluate(installed: app("1.5.6", "94576"), remote: remote)
            == .updateAvailable(latest: "1.5.8"))
        #expect(UpdateChecker.evaluate(installed: app("1.5.8", "95110"), remote: remote)
            == .updateAvailable(latest: "1.5.8"))
        #expect(UpdateChecker.evaluate(installed: app("1.5.8", "95111"), remote: remote) == .upToDate)

        let dir = try DigestOnlyInstallTests.scratch("foxmail-package-version")
        defer { try? FileManager.default.removeItem(at: dir) }
        let current = try await DigestOnlyInstallTests.makeApp(
            at: dir.appendingPathComponent("Current.app"), bundleID: bundleID,
            version: "1.5.8", build: "95111", signing: .sealed(identifier: nil))
        let stale = try await DigestOnlyInstallTests.makeApp(
            at: dir.appendingPathComponent("Stale.app"), bundleID: bundleID,
            version: "1.5.8", build: "95110", signing: .sealed(identifier: nil))
        try VendorInstaller.verifyOfferedPackageVersion(app: current, remote: remote, expectedBundleID: bundleID)
        do {
            try VendorInstaller.verifyOfferedPackageVersion(app: stale, remote: remote, expectedBundleID: bundleID)
            Issue.record("Accepted a stale Foxmail package with the same marketing version")
        } catch VendorInstaller.InstallError.packageVersionMismatch(let expected, let downloaded) {
            #expect(expected.build == "95111")
            #expect(downloaded.build == "95110")
        }
    }

    @Test func rejectsForeignRedirectsAndAcceptsNewStableSeries() throws {
        let recipe = try #require(VendorProbeRegistry.recipes.first { $0.bundleID == bundleID })
        let displayPattern = try #require(recipe.displayVersionPattern)
        for (file, marketing, build) in [
            ("Foxmail_for_Mac_1.5.6.94576.dmg", "1.5.6", "94576"),
            ("Foxmail_for_Mac_2.0.96000.dmg", "2.0", "96000"),
        ] {
            let url = cdn + file + signedQuery
            #expect(VendorProbeRecipe.extractVersion(from: url, pattern: recipe.versionPattern) == build)
            #expect(VendorProbeRecipe.extractVersion(from: url, pattern: displayPattern) == marketing)
        }
        let file = "Foxmail_for_Mac_1.5.8.95111.dmg"
        for decoy in [
            "https://other.example/" + file,
            cdn + "Foxmail_7.2.25.199.exe",
            cdn + "Foxmail_for_Mac_1.5.8.95500-beta.dmg",
            cdn + "Foxmail_for_Mac_1.5.8.95500_Intel.dmg",
            cdn + "old.dmg?next=" + cdn + file,
        ] {
            let location = decoy + signedQuery
            #expect(VendorProbeRecipe.extractVersion(from: location, pattern: recipe.versionPattern) == nil)
            #expect(VendorProbeRecipe.extractVersion(from: location, pattern: displayPattern) == nil)
        }
    }

    @Test func extractsDatedMacNotesAndKeepsTheNewestEntryForEachVersion() throws {
        let page = #"""
            <article class="changelog"><h3 class="changelog-title"><span class="float-left">Foxmail 7.2.25</span><span class="changelog-date">2026-12-01</span></h3><div class="changelog-detail-outer"><ol class="changelog-detail"><li>Windows decoy</li></ol></div></article>
            <article class="changelog changelog-unfold"><h3 class="changelog-title"><span class="float-left">Foxmail for Mac V1.5.8&nbsp;<span class="font-normal font-italic color-red">(New)</span></span><span class="changelog-date">2026-06-18</span></h3><div class="changelog-detail-outer"><ol class="changelog-detail"><li>新增：支持 Apple Silicon（Apple 芯片）；</li><li>优化：修复部分bug；</li></ol></div></article>
            <article class="changelog"><h3 class="changelog-title"><span class="float-left">Foxmail for Mac V1.5.8</span><span class="changelog-date">2025-10-14</span></h3><div class="changelog-detail-outer"><ol class="changelog-detail"><li>优化：修复部分bug；</li></ol></div></article>
            <article class="changelog"><h3 class="changelog-title"><span class="float-left">Foxmail for Mac V1.5.6</span><span class="changelog-date">2022-10-11</span></h3><div class="changelog-detail-outer"><ol class="changelog-detail"><li>Mail &amp; calendar</li></ol></div></article>
            <article class="changelog"><h3 class="changelog-title"><span class="float-left">Foxmail for Mac V1.2</span><span class="changelog-date">2013-09-26</span></h3><div class="changelog-detail-outer"><ol class="changelog-detail"><li>Archive notes</li></ol></div></article>
            """#
        let recipe = try #require(ChangelogRecipeRegistry.recipe(forBundleID: bundleID))
        #expect(recipe.recipeID == "changelog:com.tencent.Foxmail:-")
        let notes = try #require(ChangelogExtractor.extract(from: page, using: recipe))
        #expect(notes.entries.map(\.version) == ["1.5.8", "1.5.6", "1.2"])
        #expect(notes.entries.map(\.date) == ["2026-06-18", "2022-10-11", "2013-09-26"])
        #expect(notes.entries.first?.items.count == 2)
        #expect(notes.entries.first?.items.first == "新增：支持 Apple Silicon（Apple 芯片）；")
        #expect(notes.entries[1].items == ["Mail & calendar"])
    }
}
