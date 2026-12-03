import Foundation
import Testing
@testable import DuoUpdaterCore

@Suite struct AwesomeMacBatch10RecipeTests {
    @Test func seafileSelectsOnlyTheMacSyncPackage() async throws {
        let recipe = try #require(com_seafile_seafile_client.set.probes.first)
        let page = #"""
            <h3 class="download-card-title">Client for Windows</h3></div>
            <button data-download-url="https://sos-ch-dk-2.exo.io/seafile-downloads/seafile-client-9.9.99.dmg">Download</button>
            <h3 class="download-card-title">Client for Mac</h3>
            </div>
            <button class="btn btn-outline-primary download-card-download-btn" data-download-url="https://sos-ch-dk-2.exo.io/seafile-downloads/seafile-client-9.0.22.dmg">Download</button>
            <h3 class="download-card-title">Client Mac</h3></div>
            <button data-download-url="https://sos-ch-dk-2.exo.io/seafile-downloads/seadrive-3.0.28.dmg">Download</button>
            """#
        let remote = try await probe(recipe, body: page)
        #expect(remote.shortVersion == "9.0.22")
        #expect(remote.downloadURL?.lastPathComponent == "seafile-client-9.0.22.dmg")
        #expect(remote.requiresExactPackageVersion)
        #expect(VendorProbeRecipe.extractVersion(
            from: page.replacingOccurrences(of: "Client for Mac", with: "Client Mac"),
            pattern: recipe.versionPattern) == nil)
    }

    @Test func seafileWikiReadsTheVersionHeadingAndPlatformLabels() throws {
        let page = #"""
            <div class="sdoc-header-content"><span data-slate-node="text"><span data-slate-string="true">9.0</span></span></div></div></div>
            <div class="sdoc-header-content"><span data-slate-node="text"><span data-slate-string="true">9.0.22</span></span></div></div></div>
            <ul class="list-container d-flex flex-column">
                <li><span class="sdoc-li-content"><div><span>[mac] Updates Qt</span></div></span></li>
                <li><span class="sdoc-li-content"><div><span>Adds server information to sync errors</span></div></span></li>
            </ul>
            """#
        let entries = try notes(com_seafile_seafile_client.set, body: page)
        #expect(entries.map(\.version) == ["9.0.22"])
        #expect(entries.first?.items == ["[mac] Updates Qt", "Adds server information to sync errors"])
    }

    @Test func steerMousePairsTheButtonWithItsBuildAndKeepsSeparateHistoryEntries() async throws {
        let recipe = try #require(jp_plentycom_app_SteerMouse.set.probes.first)
        let page = #"""
            Ver 5.8.3<br /><a href='../../ctrl/files_sm/SteerMouse5.8.3.dmg'>Download</a>
            <a href="https://plentycom.jp/ctrl/files_sm/SteerMouse5.7.8.dmg">Legacy</a>
            <table class='tbl_rireki_main'><tr class='tbl_hd'><td class='tbl_midashi'>5.8.3　(Dec 1, 2026)</td></tr>
            <tr><td><ul><li>Adapts privacy settings</li></ul></td></tr></table>
            <table class='tbl_rireki'><tr class='tbl_hd'><td class='tbl_midashi'>5.8.2　(Nov 2, 2026)</td></tr>
            <tr><td><ul><li>Fixes double click in Finder</li></ul></td></tr>
            <tr class='tbl_hd'><td class='tbl_midashi'>5.8.1　(Oct 20, 2026)</td></tr>
            <tr><td><ul><li>Fixes update notifications</li></ul></td></tr></table>
            """#
        let remote = try await probe(recipe, body: page)
        #expect(remote.version == "5.8.3")
        #expect(remote.shortVersion == nil)
        #expect(remote.downloadURL?.lastPathComponent == "SteerMouse5.8.3.dmg")
        #expect(remote.requiresExactPackageVersion)
        let dir = try DigestOnlyInstallTests.scratch("steermouse-offered-build")
        defer { try? FileManager.default.removeItem(at: dir) }
        let current = try await DigestOnlyInstallTests.makeApp(
            at: dir.appendingPathComponent("Current.app"), bundleID: recipe.bundleID,
            version: "5.8.3(0A13)", build: "5.8.3", signing: .sealed(identifier: nil))
        let previous = try await DigestOnlyInstallTests.makeApp(
            at: dir.appendingPathComponent("Previous.app"), bundleID: recipe.bundleID,
            version: "5.8.2(0964)", build: "5.8.2", signing: .sealed(identifier: nil))
        try VendorInstaller.verifyOfferedPackageVersion(app: current, remote: remote, expectedBundleID: recipe.bundleID)
        do {
            try VendorInstaller.verifyOfferedPackageVersion(app: previous, remote: remote, expectedBundleID: recipe.bundleID)
            Issue.record("Accepted a sealed package carrying the previous SteerMouse build")
        } catch VendorInstaller.InstallError.packageVersionMismatch(let expected, let downloaded) {
            #expect(expected.build == "5.8.3")
            #expect(downloaded.build == "5.8.2")
        }
        #expect(VendorProbeRecipe.extractVersion(
            from: page.replacingOccurrences(of: "Ver 5.8.3", with: "Ver 5.8.4"),
            pattern: recipe.versionPattern) == nil)
        let entries = try notes(jp_plentycom_app_SteerMouse.set, body: page)
        #expect(entries.map(\.version) == ["5.8.3", "5.8.2", "5.8.1"])
        #expect(entries.first(where: { $0.version == "5.8.2" })?.items == ["Fixes double click in Finder"])
    }

    @Test func fdmPinsTheRollingMacInstallerAndNormalizesSharedNotes() async throws {
        let recipe = try #require(org_freedownloadmanager_fdm6.set.probes.first)
        let page = #"""
            <div class="link-row" id="mac-download-btn-arm">
              <div><div class="name">FDM 6.36.0 ARM</div><div class="hint">64-bit DMG • 57 MB</div></div>
              <a href="https://files2.freedownloadmanager.org/6/latest/fdm.dmg">Download</a>
            </div>
            <div class="link-row" id="mac-download-btn-intel">
              <div><div class="name">FDM 6.37.0 Intel</div><div class="hint">64-bit DMG • 60 MB</div></div>
              <a href="https://files2.freedownloadmanager.org/6/latest/fdm_x86_64.dmg">Download</a>
            </div>
            """#
        let remote = try await probe(recipe, body: page)
        #expect(remote.shortVersion == "6.36.0")
        #expect(remote.downloadURL?.lastPathComponent == "fdm.dmg")
        #expect(remote.requiresExactPackageVersion)
        #expect(VendorProbeRecipe.extractVersion(
            from: page.replacingOccurrences(of: "mac-download-btn-arm", with: "other-app"),
            pattern: recipe.versionPattern) == nil)
        let entries = try notes(org_freedownloadmanager_fdm6.set, body: """
            <pre>
            6.36.0.7128 [Nov 10, 2026] STABLE
            - Improves browser integration.
            - Android: adds batch downloads.

            6.35.2.7075 [Oct 23, 2026] STABLE
            - Improves add-ons.
            </pre>
            """)
        #expect(entries.map(\.version) == ["6.36.0", "6.35.2"])
        #expect(entries.first?.items == ["Improves browser integration.", "Android: adds batch downloads."])
    }

    @Test func timeOutSelectsTheCompatibleGeneralReleaseAndKeepsItsHeadings() async throws {
        let family = com_dejal_timeout.set
        let feed = try RecipeVerificationTests.StubServer(body: #"""
            <rss><channel><item>
              <sparkle:minimumSystemVersion>26.0</sparkle:minimumSystemVersion>
              <enclosure url="http://www.dejal.com/download/?prod=timeout&amp;rel=gen&amp;vers=4.1&amp;op=get" sparkle:version="4105" sparkle:shortVersionString="4.1"/>
            </item></channel></rss>
            """#, contentType: "application/xml")
        defer { feed.stop() }
        let page = #"""
            <div class="release-version">Time Out 4.2 (4201)</div><div class="release-date">TestFlight released 2026-12-02</div>
            <ul><li>TestFlight item</li></ul>
            <div class="release-version">Time Out 4.1</div><div class="release-date">(Release 4105): released 2026-11-23; requires macOS Tahoe (26.0) or later</div>
            <h4>Focus Filters</h4><ul><li>Control when breaks fire</li></ul>
            <div class="release-version">Time Out 2.9.7</div><div class="release-date">(Release 2073): released 2024-03-13; requires macOS 10.15 or later</div>
            <ul><li>Compatibility fixes</li></ul>
            """#
        let history = try RecipeVerificationTests.StubServer(body: page, contentType: "text/html")
        defer { history.stop() }
        let current = try #require(family.probes.first(where: { $0.variant == "current" }))
        let legacy = try #require(family.probes.first(where: { $0.variant == "legacy" }))
        let recipes = [current.with(url: feed.url), legacy.with(url: history.url)]
        let app = InstalledApp(
            name: "Time Out", bundleID: com_dejal_timeout.bundleID,
            shortVersion: "2.9.6", buildVersion: "2072",
            path: URL(fileURLWithPath: "/Applications/Time Out.app"),
            isMASApp: false, sparkleFeedURL: nil)
        let modern = try #require(try await VendorProbeSource(recipes: recipes, hostOSVersion: "27.2")
            .latestVersion(for: app))
        let compatible = try #require(try await VendorProbeSource(recipes: recipes, hostOSVersion: "15.7")
            .latestVersion(for: app))
        #expect(modern.version == "4105")
        #expect(modern.shortVersion == "4.1")
        #expect(modern.downloadURL?.absoluteString == "https://www.dejal.com/download/timeout-4.1.zip")
        #expect(modern.requiresExactPackageVersion)
        #expect(modern.marketingMatchesBundle)
        let newerMarketingVersion = InstalledApp(
            name: app.name, bundleID: app.bundleID, shortVersion: "4.2", buildVersion: "4100",
            path: app.path, isMASApp: false, sparkleFeedURL: nil)
        #expect(UpdateChecker.evaluate(installed: newerMarketingVersion, remote: modern) == .upToDate)
        #expect(compatible.version == "2073")
        #expect(compatible.shortVersion == "2.9.7")
        #expect(compatible.downloadURL?.lastPathComponent == "timeout-2.9.7.zip")
        let entries = try notes(family, body: page)
        #expect(entries.map(\.version) == ["4.1", "2.9.7"])
        #expect(entries.first?.content.contains(.heading("Focus Filters")) == true)
    }

    private func probe(_ recipe: VendorProbeRecipe, body: String) async throws -> RemoteVersion {
        let server = try RecipeVerificationTests.StubServer(body: body, contentType: "text/html")
        defer { server.stop() }
        let result = await VendorProbeSource().probeDiagnostic(recipe.with(url: server.url))
        return try #require(result.remote)
    }

    private func notes(_ family: AppRecipeSet, body: String) throws -> [Changelog.Entry] {
        let recipe = try #require(family.changelogs.first)
        return try #require(ChangelogExtractor.extract(from: body, using: recipe)).entries
    }
}
