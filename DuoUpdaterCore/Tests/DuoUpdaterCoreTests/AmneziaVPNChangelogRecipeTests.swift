import Foundation
import Testing
@testable import DuoUpdaterCore

struct AmneziaVPNChangelogRecipeTests {
    private func installed(_ bundleID: String, _ version: String, _ build: String?) -> InstalledApp {
        InstalledApp(name: "AmneziaVPN", bundleID: bundleID, shortVersion: version, buildVersion: build,
                     path: URL(fileURLWithPath: "/Applications/AmneziaVPN.app"), isMASApp: false, sparkleFeedURL: nil)
    }

    @Test func tagSelectionUsesBothInstalledVersionFieldsOrTheWholeOfferedTag() throws {
        let remote = RemoteVersion(shortVersion: "5.1.1.10", version: nil, downloadURL: nil, sourceName: "Homebrew")
        for build in ["9", "10"] {
            let result = UpdateResult(app: installed("com.yourcompany.AmneziaVPN", "5.1.1", build),
                                      remote: remote, status: .upToDate)
            let target = ChangelogRecipeSelection.targetVersion(for: result)
            let recipe = try #require(ChangelogRecipeSelection.recipe(for: result))
            #expect(recipe.resolvedSource(forVersion: target).lastPathComponent == "5.1.1.\(build)")
        }
        let offered = UpdateResult(app: installed("com.yourcompany.AmneziaVPN", "5.1.0", "6"), remote: remote,
                                   status: .updateAvailable(latest: "5.1.1.10"))
        #expect(ChangelogRecipeSelection.targetVersion(for: offered) == "5.1.1.10")
    }

    @Test func onlyFourPartTargetsGetATagPage() {
        let id = "com.yourcompany.AmneziaVPN"
        for build in [nil, "5.1.1", "beta"] as [String?] {
            let local = UpdateResult(app: installed(id, "5.1.1", build), remote: nil, status: .unknown)
            let remote = RemoteVersion(shortVersion: "5.1.1", version: build, downloadURL: nil, sourceName: "Vendor")
            let offered = UpdateResult(app: installed(id, "5.0.0", "5"), remote: remote,
                                       status: .updateAvailable(latest: "5.1.1"))
            for row in [local, offered] {
                #expect(ChangelogRecipeSelection.targetVersion(for: row) == nil)
                #expect(ChangelogRecipeSelection.recipe(for: row) == nil)
                #expect(ChangelogRecipeSelection.fallbackPage(for: row).url?.lastPathComponent == "releases")
            }
        }
        #expect(ChangelogRecipeSelection.installedTargetVersion(bundleID: id, shortVersion: "5.1.1.9",
                                                                 buildVersion: "8") == "5.1.1.9")
    }

    @Test func placeholderPlistsOpenTheOfficialHistory() {
        for id in ["e.AmneziaVPN", "com.yourcompany.AmneziaVPN"] {
            let result = UpdateResult(app: installed(id, "1.0", "1.0.0"), remote: nil, status: .unknown)
            #expect(ChangelogRecipeSelection.recipe(for: result) == nil)
            #expect(ChangelogRecipeSelection.fallbackPage(for: result).url?.absoluteString
                    == "https://github.com/amnezia-vpn/amnezia-client/releases")
        }
        #expect(ChangelogCatalog.url(forBundleID: "com.yourcompany.installerbase") == nil)
    }

    @Test func readsChangesBelowTheInstructionsAndKeepsPlatformHeadingsAndProse() throws {
        let recipe = try #require(com_yourcompany_AmneziaVPN.set.changelogs.first)
        let page = """
        <a aria-current="page" href="/amnezia-vpn/amnezia-client/releases/tag/5.0.1.5">5.0.1.5</a>
        <div data-test-selector="body-content" class="markdown-body"><h2>Version differences</h2>
        <h3>macOS</h3><ul><li>Use the latest .pkg installer.</li></ul>
        <h2>Changelog</h2><h3>General</h3><ul><li>Added AWG 3.1 support</li></ul>
        <p><strong>Full Changelog</strong>: <a href="/compare/a...b">a...b</a></p>
        <p>This vulnerability has been fixed in the current release.</p></div>
        <ul><li>Site navigation</li></ul>
        """
        let entry = try #require(ChangelogExtractor.extract(from: page, using: recipe)?.entries.first)
        #expect(entry.version == "5.0.1.5")
        #expect(entry.items == ["Added AWG 3.1 support", "This vulnerability has been fixed in the current release."])
        #expect(entry.content.first == .heading("General"))
        #expect(ChangelogExtractor.extract(from: page.replacingOccurrences(of: "<h2>Changelog</h2>", with: ""),
                                           using: recipe) == nil)
    }
}
