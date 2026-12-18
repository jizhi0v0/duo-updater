import CryptoKit
import Darwin
import Foundation
import Testing

@testable import DuoUpdaterCore

/// Whether an app bundle survives a trip through an Apple Archive intact.
///
/// This is the load-bearing property of storing backups off the boot volume: the
/// archive is what lets a destination filesystem that cannot represent a `.app`
/// (exFAT, an SMB share) hold one anyway. If a round trip is lossy, storing
/// backups as archives is not viable and the whole approach has to change, so
/// these tests assert the property directly rather than trusting the tool's
/// documentation.
///
/// Two separate assertions, because one does not imply the other:
///
/// - the `BackupManifest` matches, which is what the rollback gate checks; and
/// - the vendor code signature still validates, which the manifest **cannot**
///   tell us because it does not hash extended attributes.
///
/// A tree can come back byte-identical by the manifest's reckoning and still be a
/// broken app.
@Suite struct BundleArchiveTests {

    // MARK: - Fixtures

    private func scratch() -> URL {
        // UUID-suffixed: several worktrees of this repo run `swift test`
        // concurrently against the same $TMPDIR, and a shared fixture name means
        // one run deletes another's directory mid-test.
        FileManager.default.temporaryDirectory
            .appendingPathComponent("DuoBundleArchiveTest-\(UUID().uuidString)")
    }

    private func setXattr(_ name: String, _ value: String, on url: URL) throws {
        let data = Data(value.utf8)
        let rc = data.withUnsafeBytes { buf in
            setxattr(url.path, name, buf.baseAddress, buf.count, 0, 0)
        }
        try #require(rc == 0, "setxattr(\(name)) failed: \(errno)")
    }

    private func xattrNames(of url: URL) -> [String] {
        let size = listxattr(url.path, nil, 0, 0)
        guard size > 0 else { return [] }
        var buf = [CChar](repeating: 0, count: size)
        guard listxattr(url.path, &buf, size, 0) == size else { return [] }
        return buf.split(separator: 0)
            .map { String(decoding: $0.map { UInt8(bitPattern: $0) }, as: UTF8.self) }
            .sorted()
    }

    /// A bundle carrying every shape that a non-native filesystem is known to
    /// mangle: symlinks (relative and absolute), extended attributes, non-default
    /// permission bits, a hard-link pair, an empty directory, and a decomposed
    /// (NFD) filename.
    @discardableResult
    private func makeNastyBundle(in dir: URL) throws -> URL {
        let fm = FileManager.default
        let app = dir.appendingPathComponent("Fixture.app")
        let contents = app.appendingPathComponent("Contents")
        let macOS = contents.appendingPathComponent("MacOS")
        let resources = contents.appendingPathComponent("Resources")
        let versions = contents.appendingPathComponent("Frameworks/F.framework/Versions")

        for path in [macOS, resources, versions.appendingPathComponent("A"),
                     contents.appendingPathComponent("EmptyDir")] {
            try fm.createDirectory(at: path, withIntermediateDirectories: true)
        }

        let exec = macOS.appendingPathComponent("App")
        try Data("hello executable\n".utf8).write(to: exec)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: exec.path)
        try setXattr("com.apple.quarantine", "0081;00000000;Safari;", on: exec)

        let plain = resources.appendingPathComponent("plain.txt")
        try Data("plain\n".utf8).write(to: plain)
        try setXattr("com.example.custom", "some-custom-value", on: plain)

        let secret = resources.appendingPathComponent("private.txt")
        try Data("secret\n".utf8).write(to: secret)
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: secret.path)

        // `Versions/Current -> A` is the shape every framework inside a real
        // bundle uses; an absolute link is the one that breaks differently.
        try fm.createSymbolicLink(
            atPath: versions.appendingPathComponent("Current").path,
            withDestinationPath: "A")
        try fm.createSymbolicLink(
            atPath: resources.appendingPathComponent("abs-link").path,
            withDestinationPath: "/usr/bin/true")
        try fm.createSymbolicLink(
            atPath: resources.appendingPathComponent("rel-link").path,
            withDestinationPath: "../MacOS/App")

        let hardA = resources.appendingPathComponent("hard-a")
        try Data("linked content\n".utf8).write(to: hardA)
        try fm.linkItem(at: hardA, to: resources.appendingPathComponent("hard-b"))

        // Decomposed "Café.txt" — normalization differences move a manifest that
        // sorts by path string.
        try Data("accented\n".utf8)
            .write(to: resources.appendingPathComponent("Cafe\u{0301}.txt"))

        return app
    }

    /// Copy `src` to `dst` the way `BackupStore.save` does — `ditto`, as this
    /// user — so a test archives the tree production archives, not the one in
    /// `/Applications`.
    private func dittoCopy(_ src: URL, to dst: URL) async throws {
        let outcome = try await ChildProcess.run(
            "/usr/bin/ditto", [src.path, dst.path],
            standardOutput: .discard, onCancel: .runToCompletion)
        try #require(outcome.terminationStatus == 0,
                     "ditto failed: \(String(decoding: outcome.standardError, as: UTF8.self))")
    }

    /// A small, really-signed app to prove the signature survives. Scanned rather
    /// than hard-coded: no single app is guaranteed present on a dev machine.
    ///
    /// A `Task` around one `offCooperativePool` hop rather than a plain lazy
    /// initializer: the scan runs `SecStaticCodeCheckValidity` per candidate, and
    /// a static initializer runs on whichever thread first reads it — the
    /// `.enabled` trait's, on the cooperative pool.
    private static let signedApp = Task<URL?, Never> { await offCooperativePool { () -> URL? in
        let fm = FileManager.default
        let entries: [URL]
        if ProcessInfo.processInfo.environment["RUNNER_ENVIRONMENT"] == "self-hosted" {
            // Use a public, copyable signed bundle from the mini's toolchain.
            guard let developerDir = ProcessInfo.processInfo.environment["DEVELOPER_DIR"] else { return nil }
            let xcodeContents = URL(fileURLWithPath: developerDir).deletingLastPathComponent()
            entries = [xcodeContents.appendingPathComponent("Applications/Accessibility Inspector.app")]
        } else {
            guard let installed = try? fm.contentsOfDirectory(
                at: URL(fileURLWithPath: "/Applications"),
                includingPropertiesForKeys: [.fileSizeKey], options: [.skipsHiddenFiles])
            else { return nil }
            entries = installed
        }
        let candidates = entries.filter { $0.pathExtension == "app" }.sorted {
            $0.lastPathComponent < $1.lastPathComponent
        }
        for app in candidates {
            // Cheap size guard first: a 900 MB Electron app makes this test slow
            // for no extra signal.
            let size = (try? fm.subpathsOfDirectory(atPath: app.path).count) ?? .max
            guard size < 4000 else { continue }
            guard (try? SignatureVerifier.verifyCodeSignature(appAt: app)) != nil else { continue }
            return app
        }
        return nil
    } }

    // MARK: - The two load-bearing assertions

    @Test(arguments: [BundleArchive.Compression.fast, .smallest])
    func roundTripPreservesTheManifest(_ compression: BundleArchive.Compression) async throws {
        let root = scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)

        let app = try makeNastyBundle(in: root)
        let before = try #require(BackupManifest.compute(for: app))

        let archive = root.appendingPathComponent("fixture.aar")
        try await BundleArchive.archive(bundle: app, to: archive, compression: compression)

        let restored = root.appendingPathComponent("Restored.app")
        try await BundleArchive.extract(archive: archive, into: restored)

        let after = try #require(BackupManifest.compute(for: restored))
        #expect(after == before, "\(compression) round trip changed the manifest")
    }

    /// The things `BackupManifest` does **not** hash, checked directly. Without
    /// this, a round trip that dropped every extended attribute would still pass
    /// the test above.
    @Test func roundTripPreservesMetadataTheManifestIgnores() async throws {
        let root = scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)

        let app = try makeNastyBundle(in: root)
        let archive = root.appendingPathComponent("fixture.aar")
        try await BundleArchive.archive(bundle: app, to: archive)
        let restored = root.appendingPathComponent("Restored.app")
        try await BundleArchive.extract(archive: archive, into: restored)

        let fm = FileManager.default
        let exec = "Contents/MacOS/App"
        let plain = "Contents/Resources/plain.txt"
        let secret = "Contents/Resources/private.txt"

        // Extended attributes: the ones whose loss silently breaks a signature.
        #expect(xattrNames(of: restored.appendingPathComponent(exec))
            == xattrNames(of: app.appendingPathComponent(exec)))
        #expect(xattrNames(of: restored.appendingPathComponent(plain))
            .contains("com.example.custom"))

        // Permission bits.
        for relative in [exec, secret] {
            let source = try fm.attributesOfItem(atPath: app.appendingPathComponent(relative).path)
            let copy = try fm.attributesOfItem(
                atPath: restored.appendingPathComponent(relative).path)
            #expect(copy[.posixPermissions] as? Int == source[.posixPermissions] as? Int,
                    "mode changed for \(relative)")
        }

        // Symlinks stay symlinks, pointing where they pointed.
        for (relative, target) in [
            ("Contents/Frameworks/F.framework/Versions/Current", "A"),
            ("Contents/Resources/abs-link", "/usr/bin/true"),
            ("Contents/Resources/rel-link", "../MacOS/App"),
        ] {
            let path = restored.appendingPathComponent(relative).path
            #expect(try fm.destinationOfSymbolicLink(atPath: path) == target)
        }

        // Hard links stay linked rather than becoming two independent copies —
        // `ditto`, which the local backup path uses, does not manage this.
        let linkCount = try fm.attributesOfItem(
            atPath: restored.appendingPathComponent("Contents/Resources/hard-a").path)
        #expect(linkCount[.referenceCount] as? Int == 2)

        #expect(fm.fileExists(atPath: restored.appendingPathComponent("Contents/EmptyDir").path))
    }

    /// Manifest equality does not imply a valid seal, so this asks the question
    /// the manifest cannot.
    ///
    /// Archives a `ditto` copy, not the app in place, because that is what the
    /// backup path archives: `save` copies into the outbox and the transfer packs
    /// the copy. The difference is ownership. A Mac App Store app (and anything a
    /// `.pkg` laid down) is `root:wheel` in `/Applications`; packed in place, the
    /// archive records uid 0 and a non-root `extract -no-ignore-eperm` fails to
    /// chown — exit 1, no message. Picking whichever small app sorts first made
    /// that machine-dependent (`APTV.app` on one dev Mac), and it was never the
    /// production shape: `ditto` run as the user writes a user-owned copy, the
    /// App Store xattrs (`com.apple.macl` included) ride along, and the seal
    /// survives.
    @Test(.enabled { await BundleArchiveTests.signedApp.value != nil })
    func roundTripPreservesTheCodeSignature() async throws {
        let installed = try #require(await Self.signedApp.value)
        let root = scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)

        let outbox = root.appendingPathComponent("outbox", isDirectory: true)
        try FileManager.default.createDirectory(at: outbox, withIntermediateDirectories: true)
        let app = outbox.appendingPathComponent(installed.lastPathComponent)
        try await dittoCopy(installed, to: app)

        let archive = root.appendingPathComponent("signed.aar")
        try await BundleArchive.archive(bundle: app, to: archive)
        let restored = root.appendingPathComponent(app.lastPathComponent)
        try await BundleArchive.extract(archive: archive, into: restored)

        // Throws on failure; reaching the next line is the assertion.
        try await offCooperativePool { try SignatureVerifier.verifyCodeSignature(appAt: restored) }
    }

    /// Pins why the test above archives a copy, and that `extract` stays strict.
    ///
    /// A root-owned tree packed in place does not unpack for a non-root user:
    /// `-no-ignore-eperm` turns the failed chown into a failed extract rather than
    /// a quietly re-owned bundle. That strictness is deliberate (see `extract`)
    /// and must not be loosened to make a root-owned archive "work". The same
    /// tree after a user `ditto` — the copy the backup path actually packs —
    /// round-trips cleanly. `/private/etc/pam.d` is root-owned, world-readable
    /// and small on every macOS, which is all this needs.
    @Test(.enabled(if: getuid() != 0))
    func aRootOwnedTreeRefusesToUnpackButItsUserCopyRoundTrips() async throws {
        let source = URL(fileURLWithPath: "/private/etc/pam.d", isDirectory: true)
        let owner = try FileManager.default.attributesOfItem(atPath: source.path)[.ownerAccountID]
        try #require(owner as? Int == 0, "fixture is no longer root-owned")

        let root = scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)

        let inPlace = root.appendingPathComponent("in-place.aar")
        try await BundleArchive.archive(bundle: source, to: inPlace)
        await #expect(throws: BundleArchive.ArchiveError.self) {
            try await BundleArchive.extract(
                archive: inPlace, into: root.appendingPathComponent("in-place"))
        }

        let copy = root.appendingPathComponent("copy", isDirectory: true)
        try await dittoCopy(source, to: copy)
        let copied = root.appendingPathComponent("copy.aar")
        try await BundleArchive.archive(bundle: copy, to: copied)
        let restored = root.appendingPathComponent("restored", isDirectory: true)
        try await BundleArchive.extract(archive: copied, into: restored)
        #expect(try FileManager.default.contentsOfDirectory(atPath: restored.path).sorted()
            == FileManager.default.contentsOfDirectory(atPath: source.path).sorted())
    }

    // MARK: - Failure modes

    @Test func archivingAMissingBundleFails() async throws {
        let root = scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)

        let archive = root.appendingPathComponent("out.aar")
        await #expect(throws: BundleArchive.ArchiveError.self) {
            try await BundleArchive.archive(
                bundle: root.appendingPathComponent("NoSuch.app"), to: archive)
        }
        #expect(!FileManager.default.fileExists(atPath: archive.path),
                "a failed archive must not leave a file under the real name")
    }

    @Test func extractingAMissingArchiveFails() async throws {
        let root = scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)

        await #expect(throws: BundleArchive.ArchiveError.self) {
            try await BundleArchive.extract(
                archive: root.appendingPathComponent("nope.aar"),
                into: root.appendingPathComponent("out"))
        }
    }

    @Test func streamedDigestIncludesTheFinalPartialChunk() throws {
        let url = scratch()
        defer { try? FileManager.default.removeItem(at: url) }
        var bytes = Data(repeating: 0x61, count: 2 << 20)
        bytes.append(contentsOf: [0x00, 0xff, 0x42])
        try bytes.write(to: url)
        let expected = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
        #expect(try BundleArchive.sha256(of: url) == expected)
    }

    /// A truncated or altered archive must be detectable without unpacking it —
    /// this digest is the integrity gate for the copy that lives on the
    /// destination, where a tree-walking comparison is exactly what we cannot do.
    @Test func digestChangesWhenTheArchiveIsTampered() async throws {
        let root = scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)

        let app = try makeNastyBundle(in: root)
        let archive = root.appendingPathComponent("fixture.aar")
        try await BundleArchive.archive(bundle: app, to: archive)

        let original = try BundleArchive.sha256(of: archive)
        #expect(original.count == 64)
        #expect(try BundleArchive.sha256(of: archive) == original, "digest is not stable")

        var bytes = try Data(contentsOf: archive)
        bytes[bytes.count - 1] ^= 0xFF
        try bytes.write(to: archive)

        #expect(try BundleArchive.sha256(of: archive) != original)
    }

    /// A successful archive leaves the destination directory clean — no `.partial`
    /// beside it, which the destination sweeper would otherwise have to guess about.
    @Test func aSuccessfulArchiveLeavesNoPartialBehind() async throws {
        let root = scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)

        let app = try makeNastyBundle(in: root)
        let out = root.appendingPathComponent("dest", isDirectory: true)
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        try await BundleArchive.archive(bundle: app, to: out.appendingPathComponent("fixture.aar"))

        let leftovers = try FileManager.default.contentsOfDirectory(atPath: out.path)
        #expect(leftovers == ["fixture.aar"], "unexpected leftovers: \(leftovers)")
    }

    @Test func archivingReplacesAnExistingArchiveAtTheSamePath() async throws {
        let root = scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)

        let app = try makeNastyBundle(in: root)
        let archive = root.appendingPathComponent("fixture.aar")
        try Data("stale".utf8).write(to: archive)

        try await BundleArchive.archive(bundle: app, to: archive)
        let restored = root.appendingPathComponent("Restored.app")
        try await BundleArchive.extract(archive: archive, into: restored)
        #expect(FileManager.default.fileExists(
            atPath: restored.appendingPathComponent("Contents/MacOS/App").path))
    }
}
