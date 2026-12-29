import Testing
import Foundation
@testable import DuoUpdaterCore

struct PackageInstallerTests {
    @Test func rootPackagesRequireAppleIssuedDeveloperIDRatherThanAChosenCertificateName() {
        let apple = "Status: signed by a developer certificate issued by Apple for distribution"
        let certificate = "1. Developer ID Installer: Example Corp (ABCDE12345)"
        for status in ["Status: signed by a certificate trusted by Mac OS X",
                       "Status: signed by untrusted certificate", "Status: signed Apple Software", "Status: unknown"] {
            // A trusted/custom certificate can choose the same subject text and
            // even print a later Status-looking line. The first policy result
            // must still refuse root execution. Legacy handoff stays unchanged.
            let output = "\(status)\nCertificate Chain:\n\(certificate)\n\(apple)"
            #expect(!PackageInstaller.packageSignature(exitCode: 0, output: output,
                requiringAppleDeveloperID: true).isValid)
            #expect(PackageInstaller.packageSignature(exitCode: 0, output: output,
                requiringAppleDeveloperID: false).isValid)
        }
        let valid = "\(apple)\nCertificate Chain:\n\(certificate)"
        let signature = PackageInstaller.packageSignature(exitCode: 0, output: valid,
            requiringAppleDeveloperID: true)
        #expect(signature.isValid)
        #expect(signature.teamIdentifier == "ABCDE12345")
        #expect(!PackageInstaller.packageSignature(exitCode: 0, output: certificate,
            requiringAppleDeveloperID: true).isValid)
        #expect(!PackageInstaller.packageSignature(exitCode: 1, output: valid,
            requiringAppleDeveloperID: true).isValid)
    }

    @Test func parsesDeveloperIDInstallerTeamIdentifier() {
        let output = """
        Package "Example.pkg":
           Status: signed by a certificate trusted by Mac OS X
           Certificate Chain:
            1. Developer ID Installer: Example Corp (ABCDE12345)
            2. Developer ID Certification Authority
            3. Apple Root CA
        """

        #expect(PackageInstaller.packageTeamIdentifier(fromPkgutilOutput: output) == "ABCDE12345")
    }

    @Test func ignoresNonInstallerCertificates() {
        let output = """
        Package "Example.pkg":
           Status: signed by a certificate trusted by Mac OS X
           Certificate Chain:
            1. Developer ID Application: Example Corp (ABCDE12345)
            2. Developer ID Certification Authority
            3. Apple Root CA
        """

        #expect(PackageInstaller.packageTeamIdentifier(fromPkgutilOutput: output) == nil)
    }

    @Test func acceptsFlatAndBundlePackagesButRejectsSymlinks() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("pkg-entry-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let flat = root.appendingPathComponent("Flat.pkg")
        try Data("flat".utf8).write(to: flat)

        let bundle = root.appendingPathComponent("Bundle.pkg", isDirectory: true)
        try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)

        let symlink = root.appendingPathComponent("Link.pkg")
        try FileManager.default.createSymbolicLink(at: symlink, withDestinationURL: flat)

        let text = root.appendingPathComponent("Readme.txt")
        try Data("not a package".utf8).write(to: text)

        let base = root.resolvingSymlinksInPath().standardizedFileURL.path
        #expect(PackageInstaller.isPackageEntry(flat, insideResolvedPath: base))
        #expect(PackageInstaller.isPackageEntry(bundle, insideResolvedPath: base))
        #expect(!PackageInstaller.isPackageEntry(symlink, insideResolvedPath: base))
        #expect(!PackageInstaller.isPackageEntry(text, insideResolvedPath: base))
    }

    @Test func packageScratchDirectoriesAreUniquePerInstall() {
        let app = URL(fileURLWithPath: "/Applications/Example App.app", isDirectory: true)
        let first = PackageInstaller.workDirectory(forInstalledApp: app)
        let second = PackageInstaller.workDirectory(forInstalledApp: app)

        #expect(first != second)
        #expect(first.lastPathComponent.hasPrefix("DuoUpdater-pkg-Example-App-"))
        #expect(second.lastPathComponent.hasPrefix("DuoUpdater-pkg-Example-App-"))
    }

    @Test func multiPackageImagesRequireAUniqueProductMatch() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory
            .appendingPathComponent("pkg-choice-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        func package(_ name: String) throws -> URL {
            let url = root.appendingPathComponent(name)
            try Data("fixture".utf8).write(to: url)
            return url
        }

        let product = try package("Foo.pkg")
        _ = try package("FooHelper.pkg")
        _ = try package("Bar.pkg")
        #expect(PackageInstaller.preferredPackage(in: root, preferring: "Foo")?.lastPathComponent
                    == product.lastPathComponent)

        try fm.removeItem(at: product)
        #expect(PackageInstaller.preferredPackage(in: root, preferring: "Foo") == nil,
                "a helper package must not win by substring")

        for sibling in ["Foo2Helper.pkg", "Foov2Agent.pkg", "Foo360.pkg"] {
            let misleading = try package(sibling)
            #expect(PackageInstaller.preferredPackage(in: root, preferring: "Foo") == nil,
                    "a sibling product beginning with digits must not look like a version")
            try fm.removeItem(at: misleading)
        }

        let versioned = try package("Foo-2.0.pkg")
        #expect(PackageInstaller.preferredPackage(in: root, preferring: "Foo")?.lastPathComponent
                    == versioned.lastPathComponent)

        _ = try package("Foo-v3.pkg")
        #expect(PackageInstaller.preferredPackage(in: root, preferring: "Foo") == nil,
                "two plausible product packages are ambiguous")

        try fm.removeItem(at: versioned)
        try fm.removeItem(at: root.appendingPathComponent("Foo-v3.pkg"))
        for qualified in [
            "Foo-2.0-beta.pkg", "Foo-2.0-rc1.pkg", "Foo-2.0-arm64.pkg",
            "Foo-2.0-universal.pkg",
        ] {
            let packageURL = try package(qualified)
            #expect(PackageInstaller.preferredPackage(in: root, preferring: "Foo")?.lastPathComponent
                        == packageURL.lastPathComponent)
            try fm.removeItem(at: packageURL)
        }
    }

    @Test func aSinglePackageNeedsNoFilenameConvention() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory
            .appendingPathComponent("pkg-single-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let only = root.appendingPathComponent("Installer.pkg")
        try Data("fixture".utf8).write(to: only)

        #expect(PackageInstaller.preferredPackage(in: root, preferring: "Different App")?.lastPathComponent
                    == only.lastPathComponent)
    }

    /// Only a zip's unpacked tree is searched below the top level, one folder deep,
    /// and never into an app bundle or through a symbolic link.
    @Test func subfolderSearchLooksOneFolderDownAndNoFurther() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory
            .appendingPathComponent("pkg-subfolder-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        func package(_ path: String) throws -> URL {
            let url = root.appendingPathComponent(path)
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("fixture".utf8).write(to: url)
            return url
        }

        let nested = try package("exports/Foo_Sideload.pkg")
        #expect(PackageInstaller.preferredPackage(in: root, preferring: "Foo") == nil,
                "a disk image's search stays at the top level")
        #expect(PackageInstaller.preferredPackage(
            in: root, preferring: "Foo", searchingSubfolders: true)?.realPath == nested.realPath)

        let top = try package("Foo.pkg")
        #expect(PackageInstaller.preferredPackage(
            in: root, preferring: "Foo", searchingSubfolders: true)?.realPath == top.realPath,
            "a package at the top level is never weighed against nested ones")
        try fm.removeItem(at: top)

        _ = try package("other/Bar.pkg")
        #expect(PackageInstaller.preferredPackage(
            in: root, preferring: "Baz", searchingSubfolders: true) == nil,
            "two nested packages are as ambiguous as two top-level ones")
        try fm.removeItem(at: root.appendingPathComponent("other"))

        try fm.removeItem(at: nested)
        _ = try package("deeper/still/Foo.pkg")
        _ = try package("Foo.app/Foo.pkg")
        #expect(PackageInstaller.preferredPackage(
            in: root, preferring: "Foo", searchingSubfolders: true) == nil,
            "neither two folders down nor inside an app bundle")
        try fm.createSymbolicLink(
            at: root.appendingPathComponent("shortcut"),
            withDestinationURL: root.appendingPathComponent("deeper/still"))
        #expect(PackageInstaller.preferredPackage(
            in: root, preferring: "Foo", searchingSubfolders: true) == nil,
            "a link to a deeper folder does not bring its package up a level")
        try fm.removeItem(at: root.appendingPathComponent("shortcut"))
        let outside = fm.temporaryDirectory
            .appendingPathComponent("pkg-outside-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: outside, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: outside) }
        try Data("fixture".utf8).write(to: outside.appendingPathComponent("Foo.pkg"))
        try fm.createSymbolicLink(
            at: root.appendingPathComponent("linked"), withDestinationURL: outside)
        #expect(PackageInstaller.preferredPackage(
            in: root, preferring: "Foo", searchingSubfolders: true) == nil)
    }

    /// #1721: NordVPN's Sparkle enclosure is a zip declaring
    /// `sparkle:installationType="package"`, with its package one folder down.
    /// Before, the zip itself reached the gate and was refused as "not a pkg".
    @Test func aPackageZipOpensThePackageInsideIt() async throws {
        let fm = FileManager.default
        let staging = fm.temporaryDirectory
            .appendingPathComponent("zip-staging-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(
            at: staging.appendingPathComponent("exports"), withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: staging) }
        try Data("signed package".utf8).write(
            to: staging.appendingPathComponent("exports/ZZFixture_Sideload.pkg"))
        let zip = fm.temporaryDirectory.appendingPathComponent("ZZFixture-\(UUID().uuidString).zip")
        try await Self.zip(staging, to: zip)
        defer { try? fm.removeItem(at: zip) }

        let opened = Recorder()
        let gated = Recorder()
        let installer = PackageInstaller(
            opener: { await opened.record($0) },
            packageGate: { package, _ in await gated.record(package) })
        let result = try await installer.downloadAndOpen(
            url: zip,
            installedApp: URL(fileURLWithPath: "/Applications/ZZFixture.app"),
            onStage: { _ in },
            verifyDownload: { try PackageInstaller.contentFingerprint(of: $0) })
        let workDir = result.packageURL.deletingLastPathComponent()

        #expect(result.packageURL.lastPathComponent == "ZZFixture_Sideload.pkg")
        try #require(workDir.lastPathComponent.hasPrefix("DuoUpdater-pkg-ZZFixture-"))
        #expect(!fm.fileExists(atPath: workDir.appendingPathComponent("unzipped").path),
                "the rest of the unpacked tree is not kept")
        #expect(await opened.urls == [result.packageURL])
        #expect(await gated.urls.allSatisfy { $0.pathExtension == "pkg" })
        // Discard and Supersede reclaim it like a disk image's package. Also the
        // cleanup: its shape check is what keeps a regression from deleting
        // whatever directory sits above an unexpected `packageURL`.
        #expect(PackageInstaller.discardWorkDirectory(containing: result.packageURL))
    }

    /// Only a zip the source proved is parsed. Without a proof (today only a
    /// Sparkle EdDSA counts as one) it reaches the gate as a zip and is refused by
    /// its extension, unopened, as before #1721.
    @Test func anUnprovenZipIsRefusedWithoutBeingUnpacked() async throws {
        let fm = FileManager.default
        let staging = fm.temporaryDirectory
            .appendingPathComponent("zip-unproven-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: staging) }
        try Data("package".utf8).write(to: staging.appendingPathComponent("ZZFixture.pkg"))
        let zip = fm.temporaryDirectory.appendingPathComponent("ZZUnproven-\(UUID().uuidString).zip")
        try await Self.zip(staging, to: zip)
        defer { try? fm.removeItem(at: zip) }

        let opened = Recorder()
        let gated = Recorder()
        let installer = PackageInstaller(
            opener: { await opened.record($0) },
            packageGate: { package, _ in
                await gated.record(package)
                throw PackageInstaller.PackageError.noInstallablePackage
            })
        await #expect(throws: PackageInstaller.PackageError.self) {
            try await installer.downloadAndOpen(
                url: zip,
                installedApp: URL(fileURLWithPath: "/Applications/ZZFixture.app"),
                onStage: { _ in })
        }
        #expect(await gated.urls.map(\.pathExtension) == ["zip"])
        #expect(await opened.urls.isEmpty)
    }

    /// The zip is unpacked into a different file, so like a disk image it must
    /// still be the bytes the source proof covered when it is unpacked.
    @Test func aZipChangedAfterSourceVerificationIsNotUnpacked() async throws {
        let fm = FileManager.default
        let staging = fm.temporaryDirectory
            .appendingPathComponent("zip-swap-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: staging) }
        try Data("package A".utf8).write(to: staging.appendingPathComponent("ZZFixture.pkg"))
        let zip = fm.temporaryDirectory.appendingPathComponent("ZZSwap-\(UUID().uuidString).zip")
        try await Self.zip(staging, to: zip)
        defer { try? fm.removeItem(at: zip) }
        try Data("package B".utf8).write(to: staging.appendingPathComponent("ZZFixture.pkg"))
        let replacement = fm.temporaryDirectory
            .appendingPathComponent("ZZSwapB-\(UUID().uuidString).zip")
        try await Self.zip(staging, to: replacement)
        defer { try? fm.removeItem(at: replacement) }

        let opened = Recorder()
        let installer = PackageInstaller(
            opener: { await opened.record($0) },
            packageGate: { _, _ in })
        let error = await #expect(throws: PackageInstaller.PackageError.self) {
            try await installer.downloadAndOpen(
                url: zip,
                installedApp: URL(fileURLWithPath: "/Applications/ZZFixture.app"),
                onStage: { _ in },
                verifyDownload: { downloaded in
                    let fingerprint = try PackageInstaller.contentFingerprint(of: downloaded)
                    try Data(contentsOf: replacement).write(to: downloaded, options: .atomic)
                    return fingerprint
                })
        }
        #expect(error?.localizedDescription.contains("The download changed after source verification") == true)
        #expect(await opened.urls.isEmpty)
    }

    /// `ditto` keeps a zip's stored modes. A read-only folder around the package
    /// made the move out fail, and then left a work directory nothing could remove.
    @Test func aReadOnlyFolderInTheZipStillOpensAndCleansUp() async throws {
        let fm = FileManager.default
        let staging = fm.temporaryDirectory
            .appendingPathComponent("zip-readonly-\(UUID().uuidString)", isDirectory: true)
        let exports = staging.appendingPathComponent("exports")
        try fm.createDirectory(at: exports, withIntermediateDirectories: true)
        defer {
            try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: exports.path)
            try? fm.removeItem(at: staging)
        }
        try Data("signed package".utf8).write(to: exports.appendingPathComponent("ZZFixture.pkg"))
        try fm.setAttributes([.posixPermissions: 0o555], ofItemAtPath: exports.path)
        let zip = fm.temporaryDirectory.appendingPathComponent("ZZReadOnly-\(UUID().uuidString).zip")
        try await Self.zip(staging, to: zip)
        defer { try? fm.removeItem(at: zip) }

        // A name of this run's own, so a failure's leftover is found and removed
        // here: once `downloadAndOpen` throws, its work directory is not returned,
        // and a read-only one is beyond the 24-hour sweep.
        let uniqueApp = "ZZReadOnly-\(UUID().uuidString)"
        let installer = PackageInstaller(opener: { _ in }, packageGate: { _, _ in })
        let outcome = await Result {
            try await installer.downloadAndOpen(
                url: zip,
                installedApp: URL(fileURLWithPath: "/Applications/\(uniqueApp).app"),
                onStage: { _ in },
                verifyDownload: { try PackageInstaller.contentFingerprint(of: $0) })
        }
        let leftovers = try fm.contentsOfDirectory(
            at: fm.temporaryDirectory, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix("DuoUpdater-pkg-\(uniqueApp)-") }
        for leftover in leftovers {
            _ = try? await ChildProcess.run(
                "/bin/chmod", ["-R", "u+rwX", leftover.path], onCancel: .runToCompletion)
            try? fm.removeItem(at: leftover)
        }

        let result = try outcome.get()
        #expect(result.packageURL.lastPathComponent == "ZZFixture.pkg")
        #expect(leftovers.map(\.lastPathComponent)
                    == [result.packageURL.deletingLastPathComponent().lastPathComponent])
    }

    /// A folder the zip stores as 0444 (or 0100) has no search bit once `ditto`
    /// restores it: `u+w` alone left the package unfindable and the work directory
    /// unremovable. `ditto -c` cannot read such a folder to archive it, so the zip
    /// is written by hand.
    @Test func anUnsearchableFolderInTheZipStillOpens() async throws {
        let fm = FileManager.default
        let zip = fm.temporaryDirectory
            .appendingPathComponent("ZZUnsearchable-\(UUID().uuidString).zip")
        try Self.storedZip(entries: [
            ("exports/", 0o040444), ("exports/ZZFixture.pkg", 0o100444),
        ]).write(to: zip)
        defer { try? fm.removeItem(at: zip) }

        let uniqueApp = "ZZUnsearchable-\(UUID().uuidString)"
        let installer = PackageInstaller(opener: { _ in }, packageGate: { _, _ in })
        let outcome = await Result {
            try await installer.downloadAndOpen(
                url: zip,
                installedApp: URL(fileURLWithPath: "/Applications/\(uniqueApp).app"),
                onStage: { _ in },
                verifyDownload: { try PackageInstaller.contentFingerprint(of: $0) })
        }
        let leftovers = try fm.contentsOfDirectory(
            at: fm.temporaryDirectory, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix("DuoUpdater-pkg-\(uniqueApp)-") }
        for leftover in leftovers {
            _ = try? await ChildProcess.run(
                "/bin/chmod", ["-R", "u+rwX", leftover.path], onCancel: .runToCompletion)
            try? fm.removeItem(at: leftover)
        }

        #expect(try outcome.get().packageURL.lastPathComponent == "ZZFixture.pkg")
    }

    /// A zip of empty, stored entries with the given Unix modes. Empty entries have
    /// CRC 0, so nothing needs computing.
    private static func storedZip(entries: [(name: String, mode: UInt32)]) -> Data {
        var local = Data(), central = Data()
        func le16(_ v: Int, into d: inout Data) { d.append(contentsOf: [UInt8(v & 0xFF), UInt8(v >> 8 & 0xFF)]) }
        func le32(_ v: UInt32, into d: inout Data) { for i in 0..<4 { d.append(UInt8(v >> (8 * UInt32(i)) & 0xFF)) } }
        for entry in entries {
            let name = Data(entry.name.utf8)
            let offset = UInt32(local.count)
            le32(0x0403_4b50, into: &local)
            for v in [10, 0, 0, 0, 0x21] { le16(v, into: &local) }   // version, flags, stored, time, date
            for _ in 0..<3 { le32(0, into: &local) }                  // crc, sizes
            le16(name.count, into: &local); le16(0, into: &local)
            local.append(name)
            le32(0x0201_4b50, into: &central)
            for v in [0x031E, 10, 0, 0, 0, 0x21] { le16(v, into: &central) } // made by Unix
            for _ in 0..<3 { le32(0, into: &central) }
            for v in [name.count, 0, 0, 0, 0] { le16(v, into: &central) }
            le32(entry.mode << 16 | (entry.name.hasSuffix("/") ? 0x10 : 0), into: &central)
            le32(offset, into: &central)
            central.append(name)
        }
        var end = Data()
        le32(0x0605_4b50, into: &end)
        for v in [0, 0, entries.count, entries.count] { le16(v, into: &end) }
        le32(UInt32(central.count), into: &end)
        le32(UInt32(local.count), into: &end)
        le16(0, into: &end)
        return local + central + end
    }

    private static func zip(_ folder: URL, to zip: URL) async throws {
        let made = try await ChildProcess.run(
            "/usr/bin/ditto", ["-c", "-k", folder.path, zip.path], onCancel: .runToCompletion)
        #expect(made.succeeded)
    }

    /// The hand-over retires the *previous* Installer window for this app, so a
    /// package that fails the Developer-ID/Team-ID gate must not cost the user the
    /// window they already have open — nothing is closed and nothing is opened.
    @Test func aPackageThatFailsTheGateNeitherOpensNorRetiresAnything() async throws {
        let fm = FileManager.default
        let dir = PackageInstaller.workDirectory(forInstalledApp:
            URL(fileURLWithPath: "/Applications/Example App.app", isDirectory: true))
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }
        // Unsigned, so `pkgutil --check-signature` rejects it whatever else is true.
        let pkg = dir.appendingPathComponent("Example.pkg")
        try Data("not really a package".utf8).write(to: pkg)

        let opened = Recorder()
        let installer = PackageInstaller(opener: { await opened.record($0) })
        await #expect(throws: (any Error).self) {
            try await installer.reopen(
                package: pkg,
                installedApp: URL(fileURLWithPath: "/Applications/Example App.app", isDirectory: true))
        }
        #expect(await opened.urls.isEmpty)
    }

    enum PreferredFixture: String, CaseIterable {
        case matching
        case wrongMarketing
        case wrongBuild
        case missingBuild
        case wrongBundle
        case nestedBundle
        case refusedByPackageGate
        case directoryMovedDuringVerification
    }

    private static let preferredIdentity = PackageInstaller.PayloadIdentity(
        bundleID: "com.example.preferred", marketing: "4.48.0", build: "632")

    private func buildPreferredPackage(
        _ package: URL, fixture: PreferredFixture = .matching
    ) async throws {
        let root = package.deletingLastPathComponent().appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let bundle = fixture == .nestedBundle
            ? "Applications/Wrapper.app/Contents/Resources/PreferredFixture.app"
            : "Applications/PreferredFixture.app"
        let contents = root.appendingPathComponent(bundle).appendingPathComponent("Contents")
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        var fields = [
            "CFBundleIdentifier": fixture == .wrongBundle ? "com.example.other" : "com.example.preferred",
            "CFBundleShortVersionString": fixture == .wrongMarketing ? "4.47.0" : "4.48.0"
        ]
        if fixture != .missingBuild {
            fields["CFBundleVersion"] = fixture == .wrongBuild ? "631" : "632"
        }
        try PropertyListSerialization.data(fromPropertyList: fields, format: .binary, options: 0)
            .write(to: contents.appendingPathComponent("Info.plist"))
        let built = try await ChildProcess.run(
            "/usr/bin/pkgbuild",
            ["--root", root.path, "--identifier", "com.example.preferred",
             "--version", "1.0", "--install-location", "/", package.path],
            onCancel: .runToCompletion)
        try #require(built.succeeded)
    }

    @Test(arguments: [403, 404, 410])
    func expiredSignedLinkFallsBackOnceAndStillChecksThePublicPayload(status: Int) async throws {
        let server = try HTTPDownloadLoopbackServer([.init(status: status)])
        defer { server.stop() }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let package = root.appendingPathComponent("Public.pkg")
        try await buildPreferredPackage(package, fixture: status == 404 ? .wrongMarketing : .matching)
        let opened = Recorder()
        let installer = PackageInstaller(opener: { await opened.record($0) }, packageGate: { _, _ in })
        do {
            let result = try await installer.downloadAndOpen(
                url: package, signedURL: server.url, requiredPayload: Self.preferredIdentity,
                installedApp: URL(fileURLWithPath: "/Applications/PreferredFixture.app"), onStage: { _ in })
            defer { PackageInstaller.discardWorkDirectory(containing: result.packageURL) }
            #expect(status != 404)
            #expect(await opened.urls == [result.packageURL])
            #expect(result.stagedFingerprint != nil)
        } catch PackageInstaller.PackageError.packagePayloadIdentityMismatch {
            #expect(status == 404)
            #expect(await opened.urls.isEmpty)
        }
        #expect(server.requests.count == 1)
    }

    @Test func aSecondRefusalEndsTheDownload() async throws {
        let server = try HTTPDownloadLoopbackServer([.init(status: 403), .init(status: 404)])
        defer { server.stop() }
        let installer = PackageInstaller(opener: { _ in Issue.record("Unexpected handoff") })
        do {
            try await installer.downloadAndOpen(
                url: server.url, signedURL: server.url.appendingPathComponent("signed.pkg"),
                requiredPayload: Self.preferredIdentity,
                installedApp: URL(fileURLWithPath: "/Applications/PreferredFixture.app"), onStage: { _ in })
            Issue.record("Expected the second request to fail")
        } catch Downloader.DownloadError.httpStatus(404) {}
        #expect(server.requests.count == 2)
        #expect(server.unexpectedRequests.isEmpty)
    }

    @Test(arguments: [PreferredFixture.matching, .wrongMarketing, .missingBuild, .wrongBundle])
    func publicPackageStillRequiresTheOfferedReleaseAfterCacheMiss(fixture: PreferredFixture) async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let package = root.appendingPathComponent("Public.pkg")
        try await buildPreferredPackage(package, fixture: fixture)
        let opened = Recorder()
        let installer = PackageInstaller(opener: { await opened.record($0) }, packageGate: { _, _ in })
        do {
            let result = try await installer.downloadAndOpen(
                url: package,
                requiredPayload: .init(bundleID: "com.example.preferred", marketing: "4.48.0", build: nil),
                preferredPackage: (root.appendingPathComponent("Missing.pkg"), Self.preferredIdentity),
                installedApp: URL(fileURLWithPath: "/Applications/PreferredFixture.app"), onStage: { _ in })
            defer { PackageInstaller.discardWorkDirectory(containing: result.packageURL) }
            #expect(fixture == .matching)
            #expect(result.stagedFingerprint != nil)
            #expect(await opened.urls == [result.packageURL])
        } catch PackageInstaller.PackageError.packagePayloadIdentityMismatch {
            #expect(fixture != .matching)
            #expect(await opened.urls.isEmpty)
        }
    }

    @Test(arguments: PreferredFixture.allCases)
    func preferredPackageMustContainTheExactAppRelease(fixture: PreferredFixture) async throws {
        let fm = FileManager.default
        let sources = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: sources, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: sources) }
        let preferred = sources.appendingPathComponent("Preferred.pkg")
        let original = sources.appendingPathComponent("Original.pkg")
        try await buildPreferredPackage(preferred, fixture: fixture)
        try Data("original".utf8).write(to: original)

        let gated = Recorder()
        let opened = Recorder()
        let installer = PackageInstaller(
            opener: { await opened.record($0) },
            packageGate: { package, _ in
                await gated.record(package)
                if fixture == .refusedByPackageGate, package.lastPathComponent == preferred.lastPathComponent {
                    throw PackageInstaller.PackageError.unsignedPackage
                }
                if fixture == .directoryMovedDuringVerification,
                   package.lastPathComponent == preferred.lastPathComponent {
                    let directory = package.deletingLastPathComponent()
                    let moved = directory.deletingLastPathComponent().appendingPathComponent(UUID().uuidString)
                    try FileManager.default.moveItem(at: directory, to: moved)
                    try FileManager.default.moveItem(at: moved, to: directory)
                }
            })
        let installedApp = URL(fileURLWithPath: "/Applications/PreferredFixture.app")
        let outcome = try await installer.downloadAndOpen(
            url: original, preferredPackage: (preferred, Self.preferredIdentity),
            installedApp: installedApp, onStage: { _ in })
        defer { PackageInstaller.discardWorkDirectory(containing: outcome.packageURL) }

        let reusedPreferred = fixture == .matching
        let expected = reusedPreferred ? preferred.lastPathComponent : original.lastPathComponent
        #expect(outcome.packageURL.lastPathComponent == expected)
        #expect(await opened.urls == [outcome.packageURL])
        let attempts = await gated.urls
        let approvals = [expected, expected]
        #expect(attempts.map(\.lastPathComponent) == (reusedPreferred ? approvals : ["Preferred.pkg"] + approvals))
        if reusedPreferred {
            let fingerprint = try #require(outcome.stagedFingerprint)
            // An interactive reopen must stay pinned to the package whose payload
            // was checked, even when its substitute passes the ordinary gate.
            try Data("replacement".utf8).write(to: outcome.packageURL, options: .atomic)
            await #expect(throws: PackageInstaller.PackageError.self) {
                try await installer.reopen(
                    package: outcome.packageURL, installedApp: installedApp, expectedFingerprint: fingerprint)
            }
            #expect(await opened.urls == [outcome.packageURL])
        } else {
            #expect(outcome.stagedFingerprint == nil)
            let rejected = try #require(attempts.first)
            #expect(!fm.fileExists(atPath: rejected.deletingLastPathComponent().path))
        }
    }

    @Test func missingPreferredPackageDownloadsTheOriginal() async throws {
        let fm = FileManager.default
        let directory = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: directory) }
        let original = directory.appendingPathComponent("Original.pkg")
        try Data("original".utf8).write(to: original)

        let opened = Recorder()
        let installer = PackageInstaller(
            opener: { await opened.record($0) }, packageGate: { _, _ in })
        let outcome = try await installer.downloadAndOpen(
            url: original, preferredPackage: (directory.appendingPathComponent("Missing.pkg"), Self.preferredIdentity),
            installedApp: URL(fileURLWithPath: "/Applications/PreferredFixture.app"),
            onStage: { _ in })
        defer { PackageInstaller.discardWorkDirectory(containing: outcome.packageURL) }
        #expect(outcome.packageURL.lastPathComponent == original.lastPathComponent)
        #expect(await opened.urls == [outcome.packageURL])
    }

    @Test func replacementDuringBeforeOpenFailsTheFinalGate() async throws {
        let fm = FileManager.default
        let source = fm.temporaryDirectory
            .appendingPathComponent("trusted-\(UUID().uuidString).pkg")
        let uniqueApp = "Gate-\(UUID().uuidString)"
        let workPrefix = "DuoUpdater-pkg-\(uniqueApp)-"
        let tempDirectory = fm.temporaryDirectory
        let trusted = Data("trusted package".utf8)
        try trusted.write(to: source)
        defer { try? fm.removeItem(at: source) }

        let opened = Recorder()
        let installer = PackageInstaller(
            opener: { await opened.record($0) },
            // Simulates two different, valid packages signed by the same Team.
            // The Team gate accepts both; the pinned content proof must reject B.
            packageGate: { _, _ in })

        await #expect(throws: PackageInstaller.PackageError.self) {
            try await installer.downloadAndOpen(
                url: source,
                installedApp: URL(fileURLWithPath: "/Applications/\(uniqueApp).app"),
                onStage: { _ in },
                beforeOpen: {
                    // Replaces the exact approved pathname while the async hook is
                    // suspended, reproducing the original check/use window.
                    let manager = FileManager.default
                    let candidates = (try? manager.contentsOfDirectory(
                        at: tempDirectory, includingPropertiesForKeys: nil)) ?? []
                    guard let dir = candidates.first(where: {
                        $0.lastPathComponent.hasPrefix(workPrefix)
                    }), let pkg = try? manager.contentsOfDirectory(
                        at: dir, includingPropertiesForKeys: nil).first else { return }
                    try? Data("replacement package".utf8).write(to: pkg, options: .atomic)
                })
        }
        #expect(await opened.urls.isEmpty)
    }

    @Test func sourceFingerprintMismatchDoesNotRunBeforeOpen() async throws {
        let fm = FileManager.default
        let source = fm.temporaryDirectory
            .appendingPathComponent("source-proof-\(UUID().uuidString).pkg")
        try Data("source package A".utf8).write(to: source)
        defer { try? fm.removeItem(at: source) }

        let opened = Recorder()
        let retired = Flag()
        let installer = PackageInstaller(
            opener: { await opened.record($0) },
            packageGate: { _, _ in })

        await #expect(throws: PackageInstaller.PackageError.self) {
            try await installer.downloadAndOpen(
                url: source,
                installedApp: URL(fileURLWithPath: "/Applications/SourceProof.app"),
                onStage: { _ in },
                verifyDownload: { downloaded in
                    let fingerprint = try PackageInstaller.contentFingerprint(of: downloaded)
                    try Data("same-Team package B".utf8).write(to: downloaded, options: .atomic)
                    return fingerprint
                },
                beforeOpen: { await retired.set() })
        }
        #expect(!(await retired.value))
        #expect(await opened.urls.isEmpty)
    }

    @Test func bundleStylePackageCanBeFingerprintedAndHandedOff() async throws {
        let fm = FileManager.default
        let bundle = fm.temporaryDirectory
            .appendingPathComponent("Bundle-\(UUID().uuidString).pkg", isDirectory: true)
        try fm.createDirectory(
            at: bundle.appendingPathComponent("Contents", isDirectory: true),
            withIntermediateDirectories: true)
        try Data("legacy package payload".utf8).write(
            to: bundle.appendingPathComponent("Contents/Archive.pax.gz"))
        defer { try? fm.removeItem(at: bundle) }

        let opened = Recorder()
        let installer = PackageInstaller(
            opener: { await opened.record($0) },
            packageGate: { _, _ in })
        try await installer.reopen(
            package: bundle,
            installedApp: URL(fileURLWithPath: "/Applications/Fixture.app"))

        #expect(await opened.urls == [bundle])
    }

    /// The hand-off to Installer is this route's point of no return
    /// (`InstallCommit`): a caller cancelled before it opens nothing.
    /// Mutation: call `handOff` without `InstallCommit.run` → opened, red.
    @Test func aCancelledCallerHandsNothingToInstaller() async throws {
        let fm = FileManager.default
        let bundle = fm.temporaryDirectory
            .appendingPathComponent("ZZFixture-Bundle-\(UUID().uuidString).pkg", isDirectory: true)
        try fm.createDirectory(
            at: bundle.appendingPathComponent("Contents", isDirectory: true),
            withIntermediateDirectories: true)
        try Data("legacy package payload".utf8).write(
            to: bundle.appendingPathComponent("Contents/Archive.pax.gz"))
        defer { try? fm.removeItem(at: bundle) }

        let opened = Recorder()
        let installer = PackageInstaller(
            opener: { await opened.record($0) },
            packageGate: { _, _ in })
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            try await installer.reopen(
                package: bundle,
                installedApp: URL(fileURLWithPath: "/Applications/ZZFixture.app"))
        }
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(await opened.urls.isEmpty)
    }

    @Test func verifierFailureImmediatelyRemovesTheScratchDirectory() async throws {
        enum FixtureError: Error { case rejected }

        let fm = FileManager.default
        let uniqueApp = "Cleanup-\(UUID().uuidString)"
        let prefix = "DuoUpdater-pkg-\(uniqueApp)-"
        let source = fm.temporaryDirectory.appendingPathComponent("fixture-\(UUID().uuidString).pkg")
        try Data(repeating: 0xA5, count: 64 * 1024).write(to: source)
        defer { try? fm.removeItem(at: source) }

        let installer = PackageInstaller(opener: { _ in })
        await #expect(throws: FixtureError.self) {
            try await installer.downloadAndOpen(
                url: source,
                installedApp: URL(fileURLWithPath: "/Applications/\(uniqueApp).app"),
                onStage: { _ in },
                verifyDownload: { _ in throw FixtureError.rejected })
        }

        let leftovers = try fm.contentsOfDirectory(
            at: fm.temporaryDirectory, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix(prefix) }
        #expect(leftovers.isEmpty)
    }

    private actor Recorder {
        private(set) var urls: [URL] = []
        func record(_ url: URL) { urls.append(url) }
    }

    private actor Flag {
        private(set) var value = false
        func set() { value = true }
    }

    @Test func discardsOnlyOurOwnScratchDirectories() throws {
        let fm = FileManager.default
        let app = URL(fileURLWithPath: "/Applications/Example App.app", isDirectory: true)

        let ours = PackageInstaller.workDirectory(forInstalledApp: app)
        try fm.createDirectory(at: ours, withIntermediateDirectories: true)
        let pkg = ours.appendingPathComponent("Example.pkg")
        try Data("pkg".utf8).write(to: pkg)
        #expect(PackageInstaller.discardWorkDirectory(containing: pkg))
        #expect(!fm.fileExists(atPath: ours.path))

        // Wrong name: someone else's temp directory is never removed.
        let foreign = fm.temporaryDirectory
            .appendingPathComponent("Other-pkg-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: foreign, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: foreign) }
        let foreignPkg = foreign.appendingPathComponent("Example.pkg")
        try Data("pkg".utf8).write(to: foreignPkg)
        #expect(!PackageInstaller.discardWorkDirectory(containing: foreignPkg))
        #expect(fm.fileExists(atPath: foreignPkg.path))

        // Right name, wrong place: a persisted path pointing outside the temp
        // directory must not turn into a recursive delete there.
        let outside = fm.temporaryDirectory
            .appendingPathComponent("elsewhere-\(UUID().uuidString)", isDirectory: true)
            .appendingPathComponent("DuoUpdater-pkg-Example-App-x", isDirectory: true)
        try fm.createDirectory(at: outside, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: outside.deletingLastPathComponent()) }
        let outsidePkg = outside.appendingPathComponent("Example.pkg")
        try Data("pkg".utf8).write(to: outsidePkg)
        #expect(!PackageInstaller.discardWorkDirectory(containing: outsidePkg))
        #expect(fm.fileExists(atPath: outsidePkg.path))
    }

    // MARK: Declared install destinations
    //
    // Bodies below are the real `PackageInfo` headers from vendor packages
    // downloaded on 2026-08-19, trimmed to the attributes the parser reads. They
    // cover all three shapes seen across the pkg recipes.

    /// Tailscale unpacks straight into the app bundle: `install-location` IS the
    /// destination, and every `<bundle path>` is a helper *inside* it. This is the
    /// case that makes a bundle-identifier gate unworkable — the package never
    /// declares `io.tailscale.ipn.macsys`, only its sub-bundles.
    @Test func destinationIsThePayloadRootWhenItIsTheAppItself() {
        let body = """
        <pkg-info identifier="com.tailscale.ipn.macsys" version="1.102.2" \
        install-location="/Applications/Tailscale.app" auth="root">
            <bundle path="./Contents/Frameworks/Sparkle.framework/Versions/B/Updater.app" \
        id="org.sparkle-project.Sparkle.Updater"/>
            <bundle path="./Contents/Library/LoginItems/TailscaleLoginItemHelper-macsys.app" \
        id="io.tailscale.ipn.macsys.login-item-helper"/>
        </pkg-info>
        """
        let dests = PackageInstaller.destinations(inPackageInfo: body)
        #expect(dests.contains("/Applications/Tailscale.app"))
        // Helpers nested inside the bundle come along as candidates too, because
        // every `.app`-suffixed prefix is collected. Assert that explicitly rather
        // than leaving it implied — the nested entries are what make the "all
        // prefixes" strategy safe to reason about.
        #expect(dests.contains(
            "/Applications/Tailscale.app/Contents/Library/LoginItems/TailscaleLoginItemHelper-macsys.app"))
        // They are harmless as comparison targets: `AppScanner` only reports
        // bundles sitting in the directories it scans, never one buried inside
        // another app, so a nested path is never the installed app being updated.
        #expect(dests.allSatisfy { $0.hasPrefix("/Applications/Tailscale.app") },
                "every destination is inside the bundle this package updates")
    }

    /// WeChat DevTools is a flat component package rooted at `/`, so the
    /// destination comes from joining the relative bundle path onto it.
    @Test func destinationJoinsARelativeBundlePathOntoTheRoot() {
        let body = """
        <pkg-info identifier="com.tencent.wechatdevtools" version="2.02.2608182" \
        install-location="/" auth="root">
            <bundle path="./Applications/wechatwebdevtools.app" id="com.github.Electron"/>
        </pkg-info>
        """
        #expect(PackageInstaller.destinations(inPackageInfo: body)
            == ["/Applications/wechatwebdevtools.app"])
    }

    /// A single component legitimately writes more than one app. Constructed, not
    /// captured: the real Word archive spreads these across three components, and
    /// AutoUpdate actually lands under `/Library/Application Support/Microsoft/MAU2.0`.
    @Test func aPackageMayDeclareSeveralDestinations() {
        let body = """
        <pkg-info identifier="com.microsoft.word" version="16.112" \
        install-location="/Applications" auth="root">
            <bundle path="Microsoft Word.app" id="com.microsoft.Word"/>
            <bundle path="Microsoft Excel.app" id="com.microsoft.Excel"/>
        </pkg-info>
        """
        let dests = PackageInstaller.destinations(inPackageInfo: body)
        #expect(dests.contains("/Applications/Microsoft Word.app"))
        #expect(dests.contains("/Applications/Microsoft Excel.app"))
    }

    /// The property that motivates the gate: a same-vendor package for a
    /// *different* app resolves to a different destination, so it can be told
    /// apart from a genuine update even though the Team ID matches.
    @Test func aSiblingAppFromTheSameVendorIsADifferentDestination() {
        let body = """
        <pkg-info identifier="com.google.earth" install-location="/Applications" auth="root">
            <bundle path="Google Earth Pro.app" id="com.google.GoogleEarthPro"/>
        </pkg-info>
        """
        let dests = PackageInstaller.destinations(inPackageInfo: body)
        #expect(!dests.contains("/Applications/Google Chrome.app"))
        #expect(dests.contains("/Applications/Google Earth Pro.app"))
    }

    /// A body with nothing to go on yields no destinations. The gate treats that
    /// as a refusal, not as permission: an attacker substituting a package does
    /// not have to defeat the parser, only hand us one it cannot read.
    @Test func anUnreadableLayoutYieldsNoDestinations() {
        #expect(PackageInstaller.destinations(inPackageInfo: "<pkg-info/>").isEmpty)
    }

    // MARK: Destination parsing traps
    //
    // Each of these was a real defect in the first version of this parser, which
    // scanned for the substring ".app" with unanchored attribute regexes. They
    // matter because the wrong answers were non-empty: a package that parses to a
    // fabricated destination is REFUSED, so these bugs broke legitimate updates
    // rather than merely weakening the gate.

    /// A reverse-DNS directory component contains ".app" without being a bundle.
    /// Truncating there both invents a destination and loses the real one.
    @Test func aDirectoryNamedLikeABundleDoesNotTruncateThePath() {
        let body = """
        <pkg-info install-location="/">
            <bundle path="./Library/Application Support/com.vendor.app/Real.app"/>
        </pkg-info>
        """
        // The real bundle must survive. The `com.vendor.app` ancestor also ends in
        // `.app` and is indistinguishable from a bundle by name, so it comes along
        // as a candidate — harmless, since it is a path the package really writes
        // and no installed app lives there.
        #expect(PackageInstaller.destinations(inPackageInfo: body)
            .contains("/Library/Application Support/com.vendor.app/Real.app"))
    }

    /// An `.appex` is not an `.app`, and one with no app ancestor installs no
    /// application — it must contribute nothing rather than a fabricated sibling.
    @Test func anAppExtensionDoesNotBecomeAnAppDestination() {
        let body = #"<pkg-info install-location="/Applications"><bundle path="./Widget.appex"/></pkg-info>"#
        #expect(PackageInstaller.destinations(inPackageInfo: body).isEmpty)
    }

    /// A plug-in inside a bundle resolves to the bundle, not to itself.
    @Test func aNestedBundleResolvesToItsTopLevelApp() {
        let body = """
        <pkg-info install-location="/Applications/Tailscale.app">
            <bundle path="./Contents/PlugIns/ShareExtension-macsys.appex"/>
        </pkg-info>
        """
        #expect(PackageInstaller.destinations(inPackageInfo: body)
            == ["/Applications/Tailscale.app"])
    }

    /// `search-path` also ends in "path". An unanchored attribute scan picked it
    /// up and added a destination the installer never writes.
    @Test func onlyTheBundlePathAttributeIsRead() {
        let body = #"<pkg-info install-location="/Applications"><bundle search-path="/Evil.app" path="./Good.app"/></pkg-info>"#
        #expect(PackageInstaller.destinations(inPackageInfo: body)
            == ["/Applications/Good.app"])
    }

    /// A commented-out element declares nothing.
    @Test func commentedOutBundlesAreNotDestinations() {
        let body = """
        <pkg-info install-location="/Applications">
            <!-- <bundle path="./Victim.app"/> -->
            <bundle path="./Real.app"/>
        </pkg-info>
        """
        #expect(PackageInstaller.destinations(inPackageInfo: body) == ["/Applications/Real.app"])
    }

    /// Entities have to be decoded, or an app with `&` in its name is refused.
    @Test func xmlEntitiesInAnAppNameAreDecoded() {
        let body = #"<pkg-info install-location="/Applications"><bundle path="./Foo &amp; Bar.app"/></pkg-info>"#
        #expect(PackageInstaller.destinations(inPackageInfo: body)
            == ["/Applications/Foo & Bar.app"])
    }

    /// Single quotes are legal XML; the regex scan silently returned nothing.
    @Test func singleQuotedAttributesParse() {
        let body = "<pkg-info install-location='/Applications'><bundle path='./Foo.app'/></pkg-info>"
        #expect(PackageInstaller.destinations(inPackageInfo: body) == ["/Applications/Foo.app"])
    }

    /// The filesystem is case-insensitive and vendors are inconsistent.
    @Test func bundleSuffixMatchingIsCaseInsensitive() {
        let body = #"<pkg-info install-location="/Applications"><bundle path="./Foo.APP"/></pkg-info>"#
        #expect(PackageInstaller.destinations(inPackageInfo: body) == ["/Applications/Foo.APP"])
    }

    /// Malformed input yields nothing, which the gate treats as "cannot verify".
    @Test func unparsableBodyYieldsNoDestinations() {
        #expect(PackageInstaller.destinations(inPackageInfo: "not xml at all <<<").isEmpty)
    }

    // MARK: The bundle-name fallback, and its limit

    /// Why the fallback exists: AppScanner also scans `~/Applications`, and a
    /// vendor package always names `/Applications`, so a full-path comparison
    /// alone would refuse every pkg update for an app kept elsewhere.
    @Test func aNonStandardLocationFallsBackToTheBundleName() {
        let body = #"<pkg-info install-location="/Applications"><bundle path="Foo.app"/></pkg-info>"#
        let dests = PackageInstaller.destinations(inPackageInfo: body)
        #expect(dests.contains("/Applications/Foo.app"))
        // The gate compares last path components in this case, so a copy at
        // ~/Applications/Foo.app is recognised as the same product.
        let home = "/Users/someone/Applications/Foo.app"
        #expect((home as NSString).lastPathComponent
            == ("/Applications/Foo.app" as NSString).lastPathComponent)
    }

    /// …and why it must not apply in `/Applications`. Letting the name stand in
    /// for the path unconditionally would let a same-Team package that installs a
    /// like-named app somewhere else satisfy the gate for an app it never touches.
    @Test func aLikeNamedAppElsewhereIsNotTheAppInApplications() {
        let body = """
        <pkg-info install-location="/Library/Application Support/Vendor">
            <bundle path="Foo.app"/>
        </pkg-info>
        """
        let dests = PackageInstaller.destinations(inPackageInfo: body)
        #expect(dests == ["/Library/Application Support/Vendor/Foo.app"])
        // Same last component, different product location — the gate refuses this
        // for an installed /Applications/Foo.app rather than matching on the name.
        #expect(!dests.contains("/Applications/Foo.app"))
    }

    // MARK: Destinations from the Bom
    //
    // The `<bundle>` elements are a vendor's description of the payload; the Bom
    // is the payload. Reading both means a package that declares no bundles is
    // still understood — which matters now that an unreadable layout is refused
    // rather than waved through.

    @Test func aBomListingResolvesAgainstTheInstallLocation() {
        // Tailscale's shape: the payload root IS the app, so Bom paths are the
        // bundle's own contents.
        let listing = """
        .
        ./Contents
        ./Contents/MacOS/Tailscale
        ./Contents/Library/LoginItems/TailscaleLoginItemHelper-macsys.app
        """
        let d = PackageInstaller.destinations(
            inBomListing: listing, installLocation: "/Applications/Tailscale.app")
        #expect(d.contains("/Applications/Tailscale.app"))
    }

    @Test func aBomListingRootedAtSlashNamesTheAppDirectly() {
        let listing = """
        .
        ./Applications
        ./Applications/Foo.app
        ./Applications/Foo.app/Contents/Info.plist
        """
        let d = PackageInstaller.destinations(inBomListing: listing, installLocation: "/")
        #expect(d.contains("/Applications/Foo.app"))
        // A Bom lists every file inside the bundle; only the bundle is a
        // destination, not the thousands of paths under it.
        #expect(!d.contains("/Applications/Foo.app/Contents/Info.plist"))
    }

    /// `._Foo.app` is an AppleDouble sidecar carrying another file's extended
    /// attributes, not a bundle. The Bom surfaces them because they really are in
    /// the payload — Shottr's package ships one — and treating them as
    /// destinations puts paths in a refusal message that no app was installed at.
    @Test func appleDoubleSidecarsAreNotDestinations() {
        let listing = """
        ./Applications/Shottr.app
        ./Applications/._Shottr.app
        """
        let d = PackageInstaller.destinations(inBomListing: listing, installLocation: "/")
        #expect(d == ["/Applications/Shottr.app"])
    }

    @Test func aMissingInstallLocationDefaultsToTheRoot() {
        #expect(PackageInstaller.installLocation(inPackageInfo: "<pkg-info/>") == "/")
        #expect(PackageInstaller.installLocation(
            inPackageInfo: #"<pkg-info install-location=""/>"#) == "/")
        #expect(PackageInstaller.installLocation(
            inPackageInfo: #"<pkg-info install-location="/Applications"/>"#) == "/Applications")
    }
}

private extension URL {
    var realPath: String { resolvingSymlinksInPath().standardizedFileURL.path }
}
