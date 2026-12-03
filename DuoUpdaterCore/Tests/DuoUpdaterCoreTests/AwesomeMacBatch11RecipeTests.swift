import Foundation
import Testing
@testable import DuoUpdaterCore

@Suite struct AwesomeMacBatch11RecipeTests {
    @Test func cursorSenseComparesTheBuildAndRejectsADisagreeingButton() async throws {
        let recipe = try #require(jp_plentycom_CursorSense_app.set.probes.first)
        let body = #"Ver 2.5.1<br /><a href='../../ctrl/files_cs/CursorSense2.5.1.dmg'>Download</a>"#
        let remote = try await probe(recipe, body: body)
        #expect(remote.version == "2.5.1")
        #expect(remote.shortVersion == nil)
        #expect(remote.requiresExactPackageVersion)
        #expect(remote.downloadURL?.lastPathComponent == "CursorSense2.5.1.dmg")
        #expect(VendorProbeRecipe.extractVersion(
            from: body.replacingOccurrences(of: "Ver 2.5.1", with: "Ver 2.5.2"),
            pattern: recipe.versionPattern) == nil)
    }

    @Test func inkdropUsesTheMatchingARMZipAndItsDigest() async throws {
        let recipe = try #require(info_pkpk_inkdrop.set.probes.first)
        let arm = String(repeating: "A", count: 86) + "=="
        let intel = String(repeating: "B", count: 86) + "=="
        let manifest = """
            version: 6.3.1
            files:
              - url: inkdrop-6.3.1-x64-mac.zip
                sha512: \(intel)
              - url: inkdrop-6.3.1-arm64-mac.zip
                sha512: \(arm)
              - url: inkdrop-6.3.1-arm64-mac.dmg
                sha512: \(intel)
            path: inkdrop-6.3.1-x64-mac.zip
            sha512: \(intel)
            releaseDate: '2026-11-09T05:13:12.630Z'
            """
        let remote = try await probe(recipe, body: manifest)
        #expect(remote.shortVersion == "6.3.1")
        #expect(remote.downloadURL?.lastPathComponent == "inkdrop-6.3.1-arm64-mac.zip")
        #expect(remote.expectedSHA512 == arm)
        #expect(remote.requiresExactPackageVersion)

        let foreignFiles = (1...200).map { "  - url: foreign-\($0)-x64.zip\n    sha512: \(intel)" }
            .joined(separator: "\n")
        for malformed in [
            "version: 6.3.1\nfiles:\n\(foreignFiles)",
            manifest.replacingOccurrences(of: "6.3.1-arm64-mac.zip", with: "6.3.0-arm64-mac.zip"),
            manifest.replacingOccurrences(of: arm, with: "missing"),
            manifest.replacingOccurrences(of: "arm64-mac.zip", with: "arm64-linux.zip"),
        ] {
            let detection = try await probe(recipe, body: malformed)
            #expect(detection.shortVersion == "6.3.1")
            #expect(detection.vendorInstallerKind == nil)
            #expect(detection.requiresManualInstaller)
        }
    }

    @Test func inkdropReleaseNotesExcludeMobileAndPrereleases() throws {
        let recipe = try #require(info_pkpk_inkdrop.set.changelogs.first)
        let entries = try notes(recipe, body: """
            <item><title>Inkdrop Desktop v6.3.1</title>
            <description><![CDATA[<h2>Fixes</h2><ul><li>Desktop editor update</li></ul>]]></description>
            <pubDate>Mon, 09 Nov 2026 06:29:39 +0000</pubDate></item>
            <item><title>Inkdrop Mobile v6.3.2</title>
            <description><![CDATA[<ul><li>Mobile update</li></ul>]]></description><pubDate>Date</pubDate></item>
            <item><title>Inkdrop Desktop v6.4.0-rc.1</title>
            <description><![CDATA[<ul><li>Preview update</li></ul>]]></description><pubDate>Date</pubDate></item>
            """)
        #expect(entries.map(\.version) == ["6.3.1"])
        #expect(entries.first?.content.contains(.heading("Fixes")) == true)
    }

    @Test func keyboardMaestroUsesReleaseRowsWithinTheInstalledLicenseLine() async throws {
        let releases = """
            <li><a href="keyboardmaestro-1201.zip">Keyboard Maestro 12.0.1</a></li>
            <li><a href="keyboardmaestro-1110.zip">Keyboard Maestro 11.1</a></li>
            <li><a href="keyboardmaestro-1020.zip">Keyboard Maestro 10.2</a></li>
            <li><a href="keyboardmaestro-92.zip">Keyboard Maestro 9.2</a></li>
            """
        let server = try RecipeVerificationTests.StubServer(body: releases, contentType: "text/html")
        defer { server.stop() }
        let family = com_stairways_keyboardmaestro_editor.set
        let source = VendorProbeSource(recipes: family.probes.map { $0.with(url: server.url) })
        for (installed, expected, file) in [
            ("11.0.4", "11.1", "keyboardmaestro-1110.zip"),
            ("10.0.3", "10.2", "keyboardmaestro-1020.zip"),
            ("9.1", "9.2", "keyboardmaestro-92.zip"),
        ] {
            let app = InstalledApp(
                name: "Keyboard Maestro", bundleID: com_stairways_keyboardmaestro_editor.bundleID,
                shortVersion: installed, buildVersion: installed,
                path: URL(fileURLWithPath: "/Applications/Keyboard Maestro.app"),
                isMASApp: false, sparkleFeedURL: nil)
            let remote = try #require(try await source.latestVersion(for: app))
            #expect(remote.shortVersion == expected)
            #expect(remote.downloadURL?.lastPathComponent == file)
            #expect(remote.requiresExactPackageVersion)
        }
    }

    @Test func tunnelblickUsesTheNativeTrackAndLeavesTheDaemonToTheVendor() async throws {
        let feed = "https://tunnelblick.net/appcast-v4.rss"
        let build = "10.1beta04 (build 6620)"
        #expect(net_tunnelblick_tunnelblick.resolve(
            declaredFeed: feed, version: build, includeBetas: false, hasCustomPreferences: false).channel == .beta)
        #expect(net_tunnelblick_tunnelblick.resolve(
            declaredFeed: feed, version: "10.0.3", includeBetas: true, hasCustomPreferences: false).channel == .beta)
        #expect(net_tunnelblick_tunnelblick.resolve(
            declaredFeed: feed, version: "10.0.3", includeBetas: false, hasCustomPreferences: false).channel == .stable)
        #expect(net_tunnelblick_tunnelblick.resolve(
            declaredFeed: feed, version: build, includeBetas: false, hasCustomPreferences: true).channel == .undetermined)
        #expect(net_tunnelblick_tunnelblick.resolve(
            declaredFeed: "https://updates.example.com/feed.rss", version: build,
            includeBetas: false, hasCustomPreferences: false).channel == .undetermined)

        let family = net_tunnelblick_tunnelblick.set
        let beta = try #require(family.probes.first { $0.channel == .beta })
        #expect(beta.url.lastPathComponent == "appcast-v4-b.rss")
        let remote = try await probe(beta, body: """
            <item><enclosure sparkle:architectures="x86_64" sparkle:version="99999"
             sparkle:shortVersionString="99.9"/></item>
            <item><enclosure sparkle:architectures="arm64" sparkle:version="6620"
             sparkle:minimumSystemVersion="10.18" sparkle:maximumSystemVersion="999999"
             sparkle:shortVersionString="\(build)"/></item>
            """)
        #expect(remote.version == "6620")
        #expect(remote.shortVersion == build)
        #expect(remote.vendorInstallerKind == nil)
        #expect(remote.requiresManualInstaller)
        #expect(remote.pageURL?.lastPathComponent == "downloads.html")

        let releases = """
            <p><strong>10.1beta04 build 6620 (2026-11-07) <span class='red'>(SECURITY UPDATE)</span></strong></p>
            <ul><li>Beta note</li></ul>
            <p><strong>10.0.3 build 6610 (2026-11-07) <span class='red'>(SECURITY UPDATE)</span></strong></p>
            <ul><li>Stable note</li></ul></body>
            """
        for (recipe, version) in zip(family.changelogs, ["10.0.3", "10.1beta04"]) {
            #expect(try notes(recipe, body: releases).map(\.version) == [version])
        }
    }

    @Test func tunnelblickUsesTheInspectedBundlesDeployPreferences() throws {
        let root = try DigestOnlyInstallTests.scratch("tunnelblick-deploy")
        defer { try? FileManager.default.removeItem(at: root) }
        let app = root.appendingPathComponent("Tunnelblick.app")
        let deploy = app.appendingPathComponent("Contents/Resources/Deploy")
        try FileManager.default.createDirectory(at: deploy, withIntermediateDirectories: true)
        let deployedPreferences = deploy.appendingPathComponent("forced-preferences.plist")
        let system = root.appendingPathComponent("fixed-preferences.plist")
        let info = ["SUFeedURL": "https://tunnelblick.net/appcast-v4.rss", "CFBundleShortVersionString": "10.0.2"]

        func write(_ preferences: [String: Any], to url: URL) throws {
            try PropertyListSerialization.data(fromPropertyList: preferences, format: .xml, options: 0).write(to: url)
        }

        try write(["updateCheckBetas": true], to: deployedPreferences)
        #expect(net_tunnelblick_tunnelblick.resolveCurrent(
            bundleStrings: info, bundleURL: app, systemPreferences: system).channel == .beta)
        try write(["updateCheckBetas": false], to: system)
        #expect(net_tunnelblick_tunnelblick.resolveCurrent(
            bundleStrings: info, bundleURL: app, systemPreferences: system).channel == .stable)
        try write(["updateFeedURL": "https://updates.example.com/internal.rss"], to: deployedPreferences)
        #expect(net_tunnelblick_tunnelblick.resolveCurrent(
            bundleStrings: info, bundleURL: app, systemPreferences: system).channel == .stable)
        try write(["updateFeedURL": "https://updates.example.com/internal.rss"], to: system)
        #expect(net_tunnelblick_tunnelblick.resolveCurrent(
            bundleStrings: info, bundleURL: app, systemPreferences: system).channel == .undetermined)
    }

    private func probe(_ recipe: VendorProbeRecipe, body: String) async throws -> RemoteVersion {
        let server = try RecipeVerificationTests.StubServer(body: body, contentType: "text/plain")
        defer { server.stop() }
        let result = await VendorProbeSource().probeDiagnostic(recipe.with(url: server.url))
        return try #require(result.remote)
    }

    private func notes(_ recipe: ChangelogRecipe, body: String) throws -> [Changelog.Entry] {
        try #require(ChangelogExtractor.extract(from: body, using: recipe)).entries
    }
}
