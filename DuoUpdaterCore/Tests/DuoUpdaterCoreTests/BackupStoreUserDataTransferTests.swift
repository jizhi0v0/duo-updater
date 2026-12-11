import Foundation
import Testing

@testable import DuoUpdaterCore

/// The input-method user-data snapshot on the way to a backup disk and back.
///
/// The snapshot is the reason the input-method one-click was reinstated at all
/// (see `InputMethodDataBackup`), and before this change it did not survive the move to
/// an external destination: the transfer packed the bundle, wrote a sidecar that
/// looked complete, and deleted the outbox directory the snapshot was living in.
/// Measured on this Mac on 2026-09-20, by listing the backup disk directly: of
/// 46 generations under `/Volumes/…/DuoUpdater Backups`, NONE held a `UserData`
/// directory — every one was `<App>.aar` + `backup.json` — and that included
/// `com.sogou.inputmethod.sogou-…` and `com.qianwen.inputmethod.desktopime-…`,
/// both of which get a snapshot when they are installed. A rollback from that disk then restored the bundle
/// alone, silently, which is the exact downgrade-onto-newer-data case the
/// snapshot exists to prevent.
///
/// So these tests are about a round trip, not about a function: what matters is
/// that data written before an update comes back after a rollback *from the
/// disk*, and that when it cannot, the caller is told rather than the log.
///
/// Every seam here is task-local, so the suite runs in parallel with the rest.
@Suite struct BackupStoreUserDataTransferTests {

    // MARK: - Fixtures

    /// An outbox, an external destination carrying its marker, a scratch home for
    /// the user data, and an `Input Methods` directory — the install location is
    /// what makes `UpdatePolicy.isInputMethod` (and therefore the whole user-data
    /// path) apply, so the fixture bundle has to live in one.
    private func withInputMethodStores(
        _ body: (_ fixture: Fixture) async throws -> Void
    ) async throws {
        let fm = FileManager.default
        let base = fm.temporaryDirectory
            .appendingPathComponent("DuoIMEUserData-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: base) }
        let outbox = base.appendingPathComponent("outbox", isDirectory: true)
        let disk = base.appendingPathComponent("disk", isDirectory: true)
        let home = base.appendingPathComponent("home", isDirectory: true)
        // The literal suffix `UpdatePolicy.isInputMethod` matches on.
        let installed = base.appendingPathComponent("Library/Input Methods", isDirectory: true)
        for dir in [outbox, disk, installed, home.appendingPathComponent("Library/Preferences")] {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        let identity = UUID().uuidString
        try BackupVolumeMarker(identity: identity, volumeName: "TestDisk").write(to: disk)
        let destination = BackupDestination(
            kind: .external, path: disk.path, identity: identity, volumeName: "TestDisk")

        let fixture = Fixture(outbox: outbox, disk: disk, home: home, installed: installed)
        try await BackupStore.$rootOverride.withValue(outbox) {
            try await BackupStore.$destinationOverride.withValue(destination) {
                try await InputMethodDataBackup.$homeOverride.withValue(home) {
                    try await body(fixture)
                }
            }
        }
    }

    private struct Fixture {
        let outbox: URL
        let disk: URL
        let home: URL
        let installed: URL

        static let bundleName = "Fixture"
        static let bundleID = "com.example.ime"

        var app: URL { installed.appendingPathComponent("\(Self.bundleName).app") }
        var key: String { BackupStore.key(bundleID: Self.bundleID, path: app) }
        /// The learned dictionary — what a user actually loses when a rollback
        /// restores the bundle alone.
        var dictionary: URL {
            home.appendingPathComponent(
                "Library/Application Support/\(Self.bundleName)/words.db")
        }

        /// Write the bundle at the install location with `marker` inside it, the
        /// way an update replaces one.
        @discardableResult
        func writeApp(marker: String) throws -> URL {
            let fm = FileManager.default
            let contents = app.appendingPathComponent("Contents", isDirectory: true)
            try? fm.removeItem(at: app)
            try fm.createDirectory(at: contents, withIntermediateDirectories: true)
            try Data("""
            <?xml version="1.0" encoding="UTF-8"?>
            <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
            <plist version="1.0"><dict>
              <key>CFBundleExecutable</key><string>App</string>
              <key>CFBundleIdentifier</key><string>\(Self.bundleID)</string>
              <key>CFBundleName</key><string>\(Self.bundleName)</string>
              <key>CFBundlePackageType</key><string>APPL</string>
            </dict></plist>
            """.utf8).write(to: contents.appendingPathComponent("Info.plist"))
            try Data(marker.utf8).write(to: contents.appendingPathComponent("marker.txt"))
            return app
        }

        func appMarker() -> String? {
            try? String(
                contentsOf: app.appendingPathComponent("Contents/marker.txt"), encoding: .utf8)
        }

        func writeDictionary(_ text: String) throws {
            try FileManager.default.createDirectory(
                at: dictionary.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: dictionary)
        }

        func readDictionary() -> String? {
            try? String(contentsOf: dictionary, encoding: .utf8)
        }

        /// Everything `InstallCoordinator.backUp` does for an input method —
        /// the bundle copy into the pending slot, then the snapshot beside it —
        /// and the promotion that makes it the backup once the install lands.
        func backUp(version: String) async throws {
            try await BackupStore.savePending(
                appPath: app, key: key, version: version, bundleID: Self.bundleID)
            let captured = await InputMethodDataBackup.save(
                bundleName: Self.bundleName, bundleID: Self.bundleID, key: key,
                in: BackupStore.pendingBackupsRoot)
            #expect(!captured.isEmpty, "the fixture's own snapshot must have been taken")
            #expect(await BackupStore.promotePending(forKey: key))
        }

        func diskEntries() -> [String] {
            ((try? FileManager.default.contentsOfDirectory(
                atPath: disk.appendingPathComponent(key).path)) ?? []).sorted()
        }
    }

    // MARK: - Round trip

    @Test func aSelectedRestoreKeepsTheStagedDictionaryWhenTheOutboxChanges() async throws {
        try await withInputMethodStores { fixture in
            try fixture.writeApp(marker: "selected")
            try fixture.writeDictionary("selected words")
            try await fixture.backUp(version: "1")
            let selected = try #require(BackupStore.backup(forKey: fixture.key))
            let supportDirectory = fixture.dictionary.deletingLastPathComponent()
            let location = try #require(InputMethodDataBackup.locations(
                bundleName: Fixture.bundleName, bundleID: Fixture.bundleID).first { $0.original == supportDirectory })
            let source = InputMethodDataBackup.snapshotDirectory(forKey: fixture.key)
                .appendingPathComponent(location.storedName)
                .appendingPathComponent(fixture.dictionary.lastPathComponent)
            try fixture.writeApp(marker: "current")
            try fixture.writeDictionary("current words")

            try await InPlaceSwap.$preExchangeCheck.withValue({
                try Data("replacement words".utf8).write(to: source)
            }) {
                try await BackupStore.restoreReportingUserData(
                    forKey: fixture.key, over: fixture.app, matching: selected)
            }
            #expect(fixture.appMarker() == "selected")
            #expect(fixture.readDictionary() == "selected words")
            #expect(try String(contentsOf: source, encoding: .utf8) == "replacement words")
        }
    }

    @Test(arguments: [false, true])
    func missingInputMethodSettingsAreReported(captureFails: Bool) async throws {
        try await withInputMethodStores { fixture in
            let fm = FileManager.default
            try fixture.writeApp(marker: "old")
            try fixture.writeDictionary("old words")
            let settings = fixture.home.appendingPathComponent("Library/Preferences/com.example.ime.plist")
            try Data("old settings".utf8).write(to: settings)
            if captureFails { try fm.setAttributes([.posixPermissions: 0], ofItemAtPath: settings.path) }
            let app = InstalledApp(name: Fixture.bundleName, bundleID: Fixture.bundleID,
                shortVersion: "1", buildVersion: nil, path: fixture.app, isMASApp: false, sparkleFeedURL: nil)
            let backup = await InstallCoordinator.backUp(app, route: .vendor)
            #expect(backup == (captureFails ? .savedWithoutUserData(missing: 1) : .saved))
            if captureFails { try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: settings.path) }
            #expect(await BackupStore.promotePending(forKey: fixture.key))
            await InstallCoordinator.settlePendingBackup(for: app)
            if !captureFails {
                let location = try #require(InputMethodDataBackup.locations(
                    bundleName: Fixture.bundleName, bundleID: Fixture.bundleID).first { $0.original == settings })
                let snapshot = InputMethodDataBackup.snapshotDirectory(forKey: fixture.key)
                try fm.removeItem(at: snapshot.appendingPathComponent(location.storedName))
            }
            try fixture.writeApp(marker: "new")
            try fixture.writeDictionary("new words")
            try Data("new settings".utf8).write(to: settings)
            let result = try await BackupStore.restoreReportingUserData(forKey: fixture.key, over: fixture.app)
            #expect(result.userData == .partial(restored: 1, missing: 1))
            #expect(fixture.appMarker() == "old")
            #expect(fixture.readDictionary() == "old words")
            #expect(try String(contentsOf: settings, encoding: .utf8) == "new settings")
        }
    }

    @Test func failedSecondTransferPreservesThePreviousExternalGeneration() async throws {
        try await withInputMethodStores { fixture in
            let fm = FileManager.default
            try fixture.writeApp(marker: "older")
            try fixture.writeDictionary("older words")
            try await fixture.backUp(version: "1")
            let prior = try await BackupStore.transferToDestination(forKey: fixture.key)
            let oldDigest = try BundleArchive.sha256(of: prior.bundlePath)
            let oldRecord = prior.bundlePath.deletingLastPathComponent().appendingPathComponent("backup.json")
            let oldMetadata = try Data(contentsOf: oldRecord)
            try fixture.writeApp(marker: "newer")
            try fixture.writeDictionary("newer words")
            try await fixture.backUp(version: "2")
            let snapshot = InputMethodDataBackup.snapshotDirectory(forKey: fixture.key)
            let manifest = snapshot.appendingPathComponent("userdata.json")
            try fm.setAttributes([.posixPermissions: 0], ofItemAtPath: manifest.path)
            defer { try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: manifest.path) }
            do {
                _ = try await BackupStore.transferToDestination(forKey: fixture.key)
                Issue.record("expected the unreadable snapshot archive to fail")
            } catch {}
            #expect(try BundleArchive.sha256(of: prior.bundlePath) == oldDigest)
            #expect(try Data(contentsOf: oldRecord) == oldMetadata)
            #expect(BackupStore.backup(forKey: fixture.key)?.version == "2")
            #expect(BackupStore.backup(forKey: fixture.key)?.location == .outbox)
            try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: manifest.path)
            let retried = try await BackupStore.transferToDestination(forKey: fixture.key)
            #expect(retried.version == "2")
            #expect(retried.location == .destination)
            #expect(try BundleArchive.sha256(of: retried.bundlePath) != oldDigest)
        }
    }

    /// The whole point: an input method backed up on this Mac, moved to a backup
    /// disk, updated, and rolled back **from the disk** gets its dictionary back.
    ///
    /// This is the assertion the bug would have failed. It is written as a data
    /// round trip rather than as "a `UserData.aar` exists" on purpose — the file
    /// being present proves nothing about whether a restore can read it, and it
    /// was the restore side that had no path to the snapshot at all.
    @Test func aSnapshotSurvivesTheMoveToTheDiskAndComesBackOnRollback() async throws {
        try await withInputMethodStores { fixture in
            try fixture.writeApp(marker: "v1")
            try fixture.writeDictionary("the words the user taught it")
            try await fixture.backUp(version: "1.0")

            try await BackupStore.transferToDestination(forKey: fixture.key)
            // The generation is now on the disk only — the local copy is gone, so
            // nothing below can be quietly reading it instead.
            #expect(!FileManager.default.fileExists(
                atPath: fixture.outbox.appendingPathComponent(fixture.key).path))
            #expect(fixture.diskEntries()
                == ["Fixture.UserData.aar", "Fixture.aar", "backup.json"])
            #expect(BackupStore.backup(forKey: fixture.key)?.location == .destination)

            // The update lands, and the new version rewrites the dictionary.
            try fixture.writeApp(marker: "v2")
            try fixture.writeDictionary("what the new version made of it")

            let outcome = try await BackupStore.restoreReportingUserData(
                forKey: fixture.key, over: fixture.app)
            #expect(outcome.version == "1.0")
            #expect(outcome.userData == .restored(1))
            #expect(fixture.appMarker() == "v1")
            #expect(fixture.readDictionary() == "the words the user taught it")
        }
    }

    /// A rollback must not consume the snapshot it rolled back to — the disk copy
    /// is now the only one, and the first rollback might be the one that goes
    /// wrong. The archive is unpacked into the rollback's scratch, which is
    /// deleted on the way out, so this also pins that the unpack reads the disk
    /// rather than moving off it.
    @Test func rollingBackTwiceFromTheDiskStillRestoresTheData() async throws {
        try await withInputMethodStores { fixture in
            try fixture.writeApp(marker: "v1")
            try fixture.writeDictionary("original")
            try await fixture.backUp(version: "1.0")
            try await BackupStore.transferToDestination(forKey: fixture.key)

            for attempt in ["mangled", "mangled again"] {
                try fixture.writeApp(marker: "v2")
                try fixture.writeDictionary(attempt)
                let outcome = try await BackupStore.restoreReportingUserData(
                    forKey: fixture.key, over: fixture.app)
                #expect(outcome.userData == .restored(1))
                #expect(fixture.readDictionary() == "original")
            }
        }
    }

    // MARK: - Nothing to restore

    /// The case the user has to hear about: an input-method generation with no
    /// snapshot restores the bundle and says so, rather than logging it.
    ///
    /// The snapshot archive is deleted from the disk rather than never taken, so
    /// this stands in for both a generation from before snapshots travelled and
    /// one whose archive did not survive the disk.
    @Test func aRollbackWithNoSnapshotOnTheDiskReportsBundleOnly() async throws {
        try await withInputMethodStores { fixture in
            try fixture.writeApp(marker: "v1")
            try fixture.writeDictionary("original")
            try await fixture.backUp(version: "1.0")
            try await BackupStore.transferToDestination(forKey: fixture.key)
            try FileManager.default.removeItem(
                at: fixture.disk.appendingPathComponent("\(fixture.key)/Fixture.UserData.aar"))

            try fixture.writeApp(marker: "v2")
            try fixture.writeDictionary("newer data")

            let outcome = try await BackupStore.restoreReportingUserData(
                forKey: fixture.key, over: fixture.app)
            #expect(outcome.userData == .noSnapshot)
            #expect(outcome.userData.isBundleOnly)
            // The bundle still went back — a missing snapshot degrades a rollback,
            // it does not cancel it — and the live data was left exactly as it was
            // rather than half-written.
            #expect(fixture.appMarker() == "v1")
            #expect(fixture.readDictionary() == "newer data")
        }
    }

    /// A truncated or tampered snapshot archive is treated as no snapshot rather
    /// than unpacked over the user's live data. The bundle half stays fatal on a
    /// digest mismatch; this half degrades, because a wrong dictionary put back
    /// over the right one cannot be undone.
    @Test func aTamperedSnapshotArchiveDegradesToBundleOnly() async throws {
        try await withInputMethodStores { fixture in
            try fixture.writeApp(marker: "v1")
            try fixture.writeDictionary("original")
            try await fixture.backUp(version: "1.0")
            try await BackupStore.transferToDestination(forKey: fixture.key)

            let archive = fixture.disk
                .appendingPathComponent("\(fixture.key)/Fixture.UserData.aar")
            var bytes = try Data(contentsOf: archive)
            bytes[bytes.count - 1] ^= 0xFF
            try bytes.write(to: archive)

            try fixture.writeApp(marker: "v2")
            try fixture.writeDictionary("newer data")
            let outcome = try await BackupStore.restoreReportingUserData(
                forKey: fixture.key, over: fixture.app)
            #expect(outcome.userData == .noSnapshot)
            #expect(fixture.appMarker() == "v1")
            #expect(fixture.readDictionary() == "newer data")
        }
    }

    /// An app that is not an input method has no user data to speak of — its
    /// state is inside the bundle that was just restored — so a rollback must not
    /// report a gap it does not have. Without this, every ordinary rollback would
    /// start telling the user their settings were left behind.
    @Test func anOrdinaryAppReportsNoUserDataQuestion() async throws {
        try await withInputMethodStores { fixture in
            let apps = fixture.home.appendingPathComponent("Applications", isDirectory: true)
            try FileManager.default.createDirectory(at: apps, withIntermediateDirectories: true)
            let app = apps.appendingPathComponent("Ordinary.app")
            let contents = app.appendingPathComponent("Contents", isDirectory: true)
            try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
            try Data("v1".utf8).write(to: contents.appendingPathComponent("marker.txt"))
            let key = BackupStore.key(bundleID: "com.example.ordinary", path: app)
            try await BackupStore.save(
                appPath: app, key: key, version: "1.0", bundleID: "com.example.ordinary")
            try await BackupStore.transferToDestination(forKey: key)

            try Data("v2".utf8).write(to: contents.appendingPathComponent("marker.txt"))
            let outcome = try await BackupStore.restoreReportingUserData(forKey: key, over: app)
            #expect(outcome.userData == .notApplicable)
            #expect(!outcome.userData.isBundleOnly)
        }
    }

    /// An input method whose bundle is literally called `UserData.app`.
    ///
    /// Caught in review on the first round, and the failure it would have been
    /// is worth the fixture: the snapshot archive was a fixed `UserData.aar`,
    /// which is byte for byte what `archiveName(forBundle: "UserData.app")`
    /// produces. `BundleArchive.archive` deletes whatever sits at its target
    /// before renaming the new file in, so the snapshot would have overwritten
    /// the bundle archive whose digest had just been recorded — and the next
    /// line of the transfer deletes the outbox copy. The rollback point would be
    /// destroyed by taking a backup of it, and would say so only as a digest
    /// mismatch the next time someone needed it.
    ///
    /// Asserted as a round trip rather than as two file names, because the names
    /// are not the property that matters: what matters is that both halves are
    /// still restorable afterwards.
    @Test func anAppCalledUserDataDoesNotOverwriteItsOwnSnapshot() async throws {
        try await withInputMethodStores { fixture in
            let fm = FileManager.default
            let app = fixture.installed.appendingPathComponent("UserData.app")
            let contents = app.appendingPathComponent("Contents", isDirectory: true)
            try fm.createDirectory(at: contents, withIntermediateDirectories: true)
            try Data("v1".utf8).write(to: contents.appendingPathComponent("marker.txt"))
            let support = fixture.home
                .appendingPathComponent("Library/Application Support/UserData", isDirectory: true)
            try fm.createDirectory(at: support, withIntermediateDirectories: true)
            let dictionary = support.appendingPathComponent("words.db")
            try Data("original".utf8).write(to: dictionary)

            let key = BackupStore.key(bundleID: "com.example.userdata", path: app)
            try await BackupStore.save(
                appPath: app, key: key, version: "1.0", bundleID: "com.example.userdata")
            #expect(await !InputMethodDataBackup.save(
                bundleName: "UserData", bundleID: "com.example.userdata", key: key).isEmpty)
            try await BackupStore.transferToDestination(forKey: key)

            // Two archives, not one written twice.
            let entries = try fm.contentsOfDirectory(
                atPath: fixture.disk.appendingPathComponent(key).path).sorted()
            #expect(entries == ["UserData.UserData.aar", "UserData.aar", "backup.json"])

            try Data("v2".utf8).write(to: contents.appendingPathComponent("marker.txt"))
            try Data("newer".utf8).write(to: dictionary)
            let outcome = try await BackupStore.restoreReportingUserData(forKey: key, over: app)
            // The bundle's digest gate still passes — nothing overwrote it — and
            // the snapshot is there to put back.
            #expect(outcome.version == "1.0")
            #expect(outcome.userData == .restored(1))
            #expect(try String(
                contentsOf: contents.appendingPathComponent("marker.txt"), encoding: .utf8) == "v1")
            #expect(try String(contentsOf: dictionary, encoding: .utf8) == "original")
        }
    }

    // MARK: - Finding the generations already affected

    /// What can be said about the generations an earlier build already moved.
    /// They are recognised by the install path in their sidecar, in whichever
    /// store they are in, and an ordinary app is never one of them.
    @Test func generationsWithNoSnapshotAreFoundOnTheDisk() async throws {
        try await withInputMethodStores { fixture in
            try fixture.writeApp(marker: "v1")
            try fixture.writeDictionary("original")
            try await fixture.backUp(version: "1.0")
            try await BackupStore.transferToDestination(forKey: fixture.key)

            // Nothing to report while the snapshot is where it belongs.
            #expect(BackupStore.generationsMissingUserDataSnapshot().isEmpty)

            // Now the state an earlier transfer left: bundle and sidecar, no
            // snapshot. Both halves are removed, because a sidecar naming an
            // archive that is not there is its own kind of missing.
            let dir = fixture.disk.appendingPathComponent(fixture.key, isDirectory: true)
            try FileManager.default.removeItem(
                at: dir.appendingPathComponent("Fixture.UserData.aar"))
            let sidecar = dir.appendingPathComponent("backup.json")
            var decoded = try #require(try JSONSerialization.jsonObject(
                with: Data(contentsOf: sidecar)) as? [String: Any])
            decoded["userDataArchiveName"] = nil
            decoded["userDataArchiveSHA256"] = nil
            try JSONSerialization.data(withJSONObject: decoded).write(to: sidecar)

            let found = BackupStore.generationsMissingUserDataSnapshot()
            #expect(found.count == 1)
            #expect(found.first?.key == fixture.key)
            #expect(found.first?.name == "Fixture")
            #expect(found.first?.version == "1.0")
            #expect(found.first?.store.location == .destination)
        }
    }

    /// The same question asked of the outbox, and the guard against the cheap
    /// wrong answer: a `UserData` directory with no manifest cannot be restored
    /// from, so it must not count as a snapshot. `restore` reads the manifest, so
    /// anything looser here would report a rollback point that is not one.
    @Test func anOutboxGenerationWithoutAManifestCountsAsMissing() async throws {
        try await withInputMethodStores { fixture in
            try fixture.writeApp(marker: "v1")
            try fixture.writeDictionary("original")
            try await fixture.backUp(version: "1.0")
            #expect(BackupStore.generationsMissingUserDataSnapshot().isEmpty)

            try FileManager.default.removeItem(
                at: fixture.outbox
                    .appendingPathComponent(fixture.key)
                    .appendingPathComponent("UserData/userdata.json"))
            #expect(BackupStore.generationsMissingUserDataSnapshot().map(\.key) == [fixture.key])
        }
    }
}
