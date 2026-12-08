import Foundation
import Testing

@testable import DuoUpdaterCore

struct AwesomeMacBatch16RecipeTests {
    @Test(arguments: [
        ("15.7.2", "4.8.5", 15), ("26.2", "5.0.6", 26), ("27.2", "5.1.3", 27),
    ])
    func onyXSelectsThePublishedPackageForTheExactOS(os: String, latest: String, major: Int) async throws {
        let body = #"""
            <h2>OnyX 5.1.3 for macOS Golden Gate 27</h2>
            <p><a class="button" href="https://www.titanium-software.fr/download/27/OnyX.dmg">Download (7.8 MB)</a></p>
            <h1>Old versions</h1>
            <h2>OnyX 5.0.6 for macOS Tahoe 26</h2>
            <p><a href="https://www.titanium-software.fr/download/26/OnyX.dmg">Download (7.7 MB)</a></p>
            <h2>OnyX 4.8.5 for macOS Sequoia 15</h2>
            <p><a href="https://www.titanium-software.fr/download/15/OnyX.dmg">Download (7.1 MB)</a></p>
            """#
        let server = try RecipeVerificationTests.StubServer(body: body, contentType: "text/html")
        defer { server.stop() }
        let recipes = com_titanium_OnyX.set.probes.map { $0.with(url: server.url) }
        let app = copy(id: com_titanium_OnyX.bundleID, version: "4.8.4")
        let source = VendorProbeSource(recipes: recipes, hostOSVersion: os)
        let remote = try #require(try await source.latestVersion(for: app))
        #expect(remote.shortVersion == latest)
        #expect(remote.downloadURL?.absoluteString == "https://www.titanium-software.fr/download/\(major)/OnyX.dmg")
        #expect(remote.changelogURL == nil)
        #expect(remote.marketingMatchesBundle)
        #expect(try await VendorProbeSource(recipes: recipes, hostOSVersion: "28.0").latestVersion(for: app) == nil)
        let beta = copy(id: com_titanium_OnyX.bundleID, version: "5.1.2 beta")
        #expect(try await source.latestVersion(for: beta) == nil)
    }

    @Test func smartGitBindsTheStandardArmPackageToItsOwnDigestAndSeries() async throws {
        let digest = "3f4220024a18623bdfa00d006a7fe9f25e721ce7ae3ae8093b44c00d7feecaf7"
        let body = #"""
            <li class="list-group-item download-artifact-item"><a href=https://download.smartgit.dev/smartgit/smartgit-26_2_029-macos-x86_64.dmg data-release-series=26.2 data-release-version=26.2.029 data-download-os=macos></a></li>
            <li class="list-group-item download-artifact-item"><a href=https://download.smartgit.dev/smartgit/smartgit-26_2_029-macos-arm64.dmg data-release-series=26.2 data-release-version=26.2.029 data-download-os=macos></a>
            <span class=download-artifact-detail-label>SHA-256</span><div class=download-artifact-detail-value><code class=download-artifact-detail-code>\#(digest)</code></div></li>
            <li class="list-group-item download-artifact-item"><a href=https://download.smartgit.dev/smartgit/smartgit-26_2_029-no-git-macos-arm64.dmg data-release-series=26.2 data-release-version=26.2.029 data-download-os=macos></a>
            <span class=download-artifact-detail-label>SHA-256</span><div class=download-artifact-detail-value><code class=download-artifact-detail-code>aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa</code></div></li>
            """#
        let server = try RecipeVerificationTests.StubServer(body: body, contentType: "text/html")
        defer { server.stop() }
        let recipes = com_syntevo_smartgit.set.probes.map { $0.with(url: server.url) }
        let source = VendorProbeSource(recipes: recipes)
        let id = com_syntevo_smartgit.bundleID
        let app = copy(id: id, version: "26.2.027")
        let remote = try #require(try await source.latestVersion(for: app))
        #expect(remote.shortVersion == "26.2.029")
        #expect(remote.downloadURL?.lastPathComponent == "smartgit-26_2_029-macos-arm64.dmg")
        #expect(remote.expectedSHA256 == digest)
        #expect(remote.marketingMatchesBundle)
        #expect(try await source.latestVersion(for: copy(id: id, version: "26.1.057")) == nil)
        #expect(try await source.latestVersion(for: copy(id: id, version: "26.2.025")) == nil)

        let noDigest = try RecipeVerificationTests.StubServer(
            body: body.replacingOccurrences(of: digest, with: ""), contentType: "text/html")
        defer { noDigest.stop() }
        let detectionOnly = VendorProbeSource(recipes: recipes.map { $0.with(url: noDigest.url) })
        let unresolved = try #require(try await detectionOnly.latestVersion(for: app))
        #expect(unresolved.shortVersion == "26.2.029")
        #expect(unresolved.vendorInstallerKind == nil)
    }

    @Test func smartGitOnlySwapsTheDirectCopyWithBundledGit() throws {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: path) }
        let git = path.appendingPathComponent("Contents/Resources/git/bin/git")
        try FileManager.default.createDirectory(at: git.deletingLastPathComponent(), withIntermediateDirectories: true)
        let app = copy(id: com_syntevo_smartgit.bundleID, version: "26.2.027", path: path)
        let vendor = RemoteVersion(shortVersion: "26.2.029", version: nil, downloadURL: nil, sourceName: "Vendor")
        let brew = RemoteVersion(shortVersion: "26.2.029", version: nil, downloadURL: nil, sourceName: "Homebrew")
        #expect(OneClickGateRegistry.withholding(app, offering: vendor) != nil)
        #expect(OneClickGateRegistry.withholding(app, offering: brew) == nil)
        #expect(OneClickGateRegistry.lacksVendorBundleExecutable(
            for: app.bundleID, offering: vendor, in: path))
        try Data().write(to: git)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: git.path)
        #expect(OneClickGateRegistry.withholding(app, offering: vendor) == nil)
        #expect(!OneClickGateRegistry.lacksVendorBundleExecutable(
            for: app.bundleID, offering: vendor, in: path))
    }

    @Test func notesExcludeUnreleasedAndPrereleaseHeadings() throws {
        #expect(ChangelogRecipeRegistry.recipe(forBundleID: com_titanium_OnyX.bundleID, version: "4.8.5") == nil)
        #expect(ChangelogRecipeRegistry.recipe(forBundleID: com_titanium_OnyX.bundleID, version: "5.1.3") != nil)
        #expect(ChangelogRecipeRegistry.recipe(forBundleID: com_titanium_OnyX.bundleID, version: "5.2.0") == nil)
        #expect(ChangelogRecipeRegistry.recipe(forBundleID: com_syntevo_smartgit.bundleID, version: "26.1.057") == nil)
        #expect(ChangelogRecipeRegistry.recipe(forBundleID: com_syntevo_smartgit.bundleID, version: "26.2.027") != nil)
        let onyx = #"""
            <h2>OnyX 5.1.4 in progress...</h2>
            <p>• Application uninstaller improved</p>
            <h2>OnyX 5.1.3</h2>
            <p>• Panes reorganized<br>• Application uninstaller improved</p>
            """#
        let notes = try #require(ChangelogExtractor.extract(from: onyx, using: com_titanium_OnyX.set.changelogs[0]))
        #expect(notes.entries.map(\.version) == ["5.1.3"])
        #expect(notes.entries.first?.items == ["Panes reorganized", "Application uninstaller improved"])
        #expect(ChangelogExtractor.extract(
            from: onyx.replacingOccurrences(of: "5.1.", with: "5.2."),
            using: com_titanium_OnyX.set.changelogs[0]) == nil)

        let smartGit = """
            # SmartGit 26.2.029 (2026-12-07)

            ## Fixed Bugs
            - Graph: revealing a commit could cause an internal error

            # SmartGit 26.2.027 GA (2026-11-30)

            ## Fixed Bugs
            - Agents: long dictations could exceed the transcription upload limit

            # SmartGit 26.2.025 RC (2026-11-25)

            - This entry is a release candidate.
            """
        let log = try #require(ChangelogExtractor.extract(
            from: smartGit, using: com_syntevo_smartgit.set.changelogs[0]))
        #expect(log.entries.map(\.version) == ["26.2.029", "26.2.027"])
        #expect(log.entries.first?.content == [
            .heading("Fixed Bugs"), .note("Graph: revealing a commit could cause an internal error"),
        ])
    }

    private func copy(
        id: String, version: String,
        path: URL = URL(fileURLWithPath: "/Fixture/Sample.app")
    ) -> InstalledApp {
        InstalledApp(name: "Sample", bundleID: id, shortVersion: version, buildVersion: nil,
                     path: path, isMASApp: false, sparkleFeedURL: nil, releaseChannel: .stable)
    }
}
