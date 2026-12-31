import Foundation
import Testing
@testable import DuoUpdaterCore

@Suite struct InputMethodRestoreTests {
    enum Failure: Error { case blocked }

    struct Fixture {
        let home: URL
        let method: InputMethodHandoff.Method
        var id: String {
            switch method {
            case .doubao: AppScanner.doubaoImeBundleID
            case .weType: "com.tencent.inputmethod.wetype"
            case .qianwen: "com.qianwen.inputmethod.desktopime"
            case .baidu: "com.baidu.inputmethod.BaiduIM"
            }
        }
        var app: URL { home.appendingPathComponent("Library/Input Methods/\(method.rawValue).app") }
        var root: URL { home.appendingPathComponent("store") }
        var support: URL { home.appendingPathComponent("Library/Application Support/" + (method == .baidu ? "BaiduInput" : method.rawValue)) }
        var words: URL { support.appendingPathComponent(method == .qianwen ? "Qime/quick_phrases.json" : "EngineUserDict/words") }
        var cache: URL { support.appendingPathComponent(method == .qianwen ? "updates/pending-install.json" : "Updates/DownloadSessions/installer") }
        var pref: URL { home.appendingPathComponent("Library/Preferences/\(id).plist") }
        var scratch: URL { home.appendingPathComponent("scratch") }
        var snapshot: URL { InputMethodDataBackup.snapshotDirectory(forKey: "test", in: root) }

        var profileFiles: [URL] {
            guard method == .qianwen else { return [words, pref, support.appendingPathComponent("EngineUserDict/Updates")] }
            return [words, pref] + ["Qime/qianwen_engine_preferences.conf", "Qime/settings-helper-state.json",
                                    "Qime/qw.userdb/entry", "Qime/updates/keep"].map { support.appendingPathComponent($0) }
        }

        func write(_ value: String) throws {
            var files = profileFiles + [cache]
            if method == .qianwen {
                files += ["updates/silent-install-session.json", "updates/installer.dmg"].map { support.appendingPathComponent($0) }
                if try home.resourceValues(forKeys: [.volumeSupportsCaseSensitiveNamesKey]).volumeSupportsCaseSensitiveNames == true {
                    files.append(support.appendingPathComponent("Updates/keep"))
                }
            }
            for url in files {
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try Data(value.utf8).write(to: url)
            }
        }

        func prepare() async throws -> InputMethodDataBackup.PreparedRestore {
            try await InputMethodDataBackup.prepareRestore(from: snapshot, in: scratch, method: method, bundleID: id)
        }

        func verifyCurrent() throws {
            for url in profileFiles + [cache] { #expect(try Data(contentsOf: url) == Data("current".utf8)) }
        }
    }

    private func withSnapshot(_ method: InputMethodHandoff.Method = .doubao,
                              body: (Fixture) async throws -> Void) async throws {
        let files = FileManager.default
        let home = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let fixture = Fixture(home: home, method: method)
        defer { try? files.removeItem(at: home) }
        for folder in [fixture.root.appendingPathComponent("test"), fixture.scratch,
                       fixture.app.appendingPathComponent("Contents"),
                       fixture.app.appendingPathComponent(InPlaceSwap.rotationStagedName)] {
            try files.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        try await InputMethodDataBackup.$homeOverride.withValue(home) {
            try fixture.write("saved")
            let saved = await InputMethodDataBackup.save(bundleName: method.rawValue, bundleID: fixture.id,
                                                         key: "test", in: fixture.root)
            try #require(saved.count == 2)
            try fixture.write("current")
            try await body(fixture)
        }
    }

    @Test func baiduCapturesOnlyTheDictionaryAndExactPreferences() async throws {
        try await withSnapshot(.baidu) { f in
            let fm = FileManager.default
            for relative in ["Application Support/BaiduIM/words", "Containers/\(f.id)/words",
                             "Preferences/\(f.id).installer.plist", "Preferences/OtherBaiduInput.plist"] {
                let other = f.home.appendingPathComponent("Library/" + relative)
                try fm.createDirectory(at: other.deletingLastPathComponent(), withIntermediateDirectories: true)
                try Data("unrelated".utf8).write(to: other)
            }
            try #require(await InputMethodDataBackup.stageCompleteSnapshot(
                bundleName: "BaiduIM", bundleID: f.id, key: "test", in: f.scratch))
            let saved = f.scratch.appendingPathComponent("UserData")
            #expect(try Set(fm.contentsOfDirectory(atPath: saved.path)) ==
                ["Application_Support-BaiduInput", "Preferences-\(f.id).plist", "userdata.json"])
            #expect(InputMethodDataBackup.locations(bundleName: "BaiduInput", bundleID: f.id).isEmpty)
            await #expect(throws: InputMethodDataBackup.UnavailableSnapshot.self) {
                try await InputMethodDataBackup.restore(forKey: "test", from: f.snapshot)
            }
            try f.verifyCurrent()
        }
    }

    @Test(arguments: ["dictionary", "preferences", "parent"])
    func baiduRejectsRedirectedProfileLocations(_ redirected: String) async throws {
        try await withSnapshot(.baidu) { f in
            let fm = FileManager.default
            let source = redirected == "parent" ? f.pref.deletingLastPathComponent()
                : redirected == "dictionary" ? f.support : f.pref
            let other = f.home.appendingPathComponent("unrelated")
            try fm.moveItem(at: source, to: other)
            try fm.createSymbolicLink(at: source, withDestinationURL: other)
            #expect(await !InputMethodDataBackup.stageCompleteSnapshot(
                bundleName: "BaiduIM", bundleID: f.id, key: "test", in: f.scratch))
            await #expect(throws: InputMethodDataBackup.UnavailableSnapshot.self) { try await f.prepare() }
            try f.verifyCurrent()
        }
    }

    @Test(arguments: [true, false])
    func baiduExchangesDataAgainstThePrivilegedStage(commit: Bool) async throws {
        try await withSnapshot(.baidu) { f in
            let fm = FileManager.default
            let stage = f.scratch.appendingPathComponent("BaiduIM.app/Contents")
            let live = f.app.appendingPathComponent("Contents")
            try fm.createDirectory(at: stage, withIntermediateDirectories: true)
            let plan = try await f.prepare()
            do {
                try plan.exchange(over: f.app, stagedContents: stage, check: {}, finish: {
                    for file in [f.words, f.pref] { #expect(try Data(contentsOf: file) == Data("saved".utf8)) }
                    guard commit else { throw Failure.blocked }
                    try #require(renamex_np(stage.path, live.path, UInt32(RENAME_SWAP)) == 0)
                })
                #expect(commit)
                for file in [f.words, f.pref] { #expect(try Data(contentsOf: file) == Data("saved".utf8)) }
            } catch Failure.blocked {
                #expect(!commit)
                try f.verifyCurrent()
            }
            #expect(InputMethodDataBackup.pendingRestoreRefusal(.baidu) == nil)
        }
    }

    @Test func baiduRejectsAProfileThatAppearsAfterPreparation() async throws {
        try await withSnapshot(.baidu) { f in
            let fm = FileManager.default
            try fm.removeItem(at: f.pref)
            try #require(await InputMethodDataBackup.stageCompleteSnapshot(
                bundleName: "BaiduIM", bundleID: f.id, key: "test", in: f.scratch))
            let plan = try await InputMethodDataBackup.prepareRestore(
                from: f.scratch.appendingPathComponent("UserData"), in: f.scratch, method: f.method, bundleID: f.id)
            try Data("late".utf8).write(to: f.pref)
            #expect(throws: InputMethodDataBackup.UnavailableSnapshot.self) {
                try plan.exchange(over: f.app, check: {}, finish: { Issue.record("Must not commit") })
            }
            #expect(try Data(contentsOf: f.pref) == Data("late".utf8))
            #expect(try Data(contentsOf: f.words) == Data("current".utf8))
        }
    }

    @Test func baiduLostReplyRetainsBothProfilesAndTheRealStageIdentity() async throws {
        try await withSnapshot(.baidu) { f in
            let stage = f.scratch.appendingPathComponent("BaiduIM.app/Contents")
            let live = f.app.appendingPathComponent("Contents")
            try FileManager.default.createDirectory(at: stage, withIntermediateDirectories: true)
            let plan = try await f.prepare()
            typealias Restore = InputMethodDataBackup.PreparedRestore
            #expect(throws: Restore.RecoveryRequired.self) {
                try plan.exchange(over: f.app, stagedContents: stage, check: {}, finish: {
                    try #require(renamex_np(stage.path, live.path, UInt32(RENAME_SWAP)) == 0)
                    throw Failure.blocked
                })
            }
            let pending = Restore.pending(.baidu, home: f.home)
            let journal = try JSONDecoder().decode(Restore.Journal.self, from: Data(contentsOf: pending.appendingPathComponent("restore.json")))
            #expect(try Restore.Identity.read(live) == journal.after)
            #expect(try Data(contentsOf: f.words) == Data("saved".utf8))
            #expect(try Data(contentsOf: pending.appendingPathComponent("Application_Support-BaiduInput/EngineUserDict/words")) == Data("current".utf8))
        }
    }

    @Test func aSuccessfulDittoExitDoesNotExcuseDiagnostics() async throws {
        try await withSnapshot(.qianwen) { f in
            // Verbose mode reliably exercises stderr even on systems where an
            // unreadable descendant also produces a nonzero exit status.
            let copy = try await ChildProcess.run("/usr/bin/ditto",
                ["-V", f.words.path, f.scratch.appendingPathComponent("copy").path],
                standardOutput: .discard, onCancel: .runToCompletion)
            try #require(copy.succeeded && !copy.standardError.isEmpty)
            #expect(!InputMethodDataBackup.copySucceeded(copy))
        }
    }

    private func withQianwenBackup(_ body: (Fixture, String, URL) async throws -> Void) async throws {
        try await withSnapshot(.qianwen) { f in
            let info = try PropertyListSerialization.data(fromPropertyList: [
                "CFBundleIdentifier": f.id, "CFBundleShortVersionString": "1.2.26", "CFBundleVersion": "1.2.26.41",
                "CFBundleExecutable": f.method.rawValue, "QianwenSubVersion": "release", "QianwenUpdateChannel": "stable"
            ], format: .xml, options: 0)
            try info.write(to: f.app.appendingPathComponent("Contents/Info.plist"))
            try await BackupStore.$rootOverride.withValue(f.root) {
                try await BackupStore.$destinationOverride.withValue(.local) {
                    try await InstallJournal.$rootOverride.withValue(f.home.appendingPathComponent("journal")) {
                        let key = BackupStore.key(bundleID: f.id, path: f.app)
                        try await BackupStore.save(appPath: f.app, key: key, version: "1.2.26", bundleID: f.id)
                        let previous = InputMethodDataBackup.snapshotDirectory(forKey: key)
                        try FileManager.default.moveItem(at: f.snapshot, to: previous)
                        try await body(f, key, previous.appendingPathComponent("Application_Support-QianwenIME/Qime/quick_phrases.json"))
                    }
                }
            }
        }
    }

    // Unsigned fixtures can exercise the data layer independently of the
    // signed end-to-end publication checks in manual-guidance.
    private func seedPendingProfile(_ f: Fixture, key: String) async throws {
        try await BackupStore.savePending(appPath: f.app, key: key, version: "1.2.26",
                                          buildVersion: "1.2.26.41", bundleID: f.id)
        let generation = BackupStore.pendingBackupsRoot.appendingPathComponent(key)
        try #require(await InputMethodDataBackup.stageCompleteSnapshot(
            bundleName: f.method.rawValue, bundleID: f.id, key: key, in: generation))
    }

    @Test func anUnsignedQianwenCopyCannotReplaceEitherBackupGeneration() async throws {
        try await withQianwenBackup { f, key, previous in
            let app = InstalledApp(name: f.method.rawValue, bundleID: f.id, shortVersion: "1.2.26",
                                   buildVersion: "1.2.26.41", path: f.app, isMASApp: false, sparkleFeedURL: nil)
            let lock = ProcessInstallLock(url: f.home.appendingPathComponent("install.lock"))
            try await seedPendingProfile(f, key: key)
            let root = BackupStore.pendingBackupsRoot
            let pending = root.appendingPathComponent(key)
            let meta = pending.appendingPathComponent("backup.json")
            let original = try Data(contentsOf: meta)
            try f.write("next")
            let outcome = await InstallCoordinator.backUp(app, route: .vendor)
            #expect(outcome == .failed)
            #expect(!InputMethodHandoff.backupPermitsInstall(outcome, for: app))
            #expect(await InstallCoordinator.settlePendingBackup(for: app, lock: lock) == .kept)
            #expect(try Data(contentsOf: meta) == original)
            #expect(try Data(contentsOf: previous) == Data("saved".utf8))
            let contents = try FileManager.default.contentsOfDirectory(atPath: root.path)
            #expect(!contents.contains { $0.hasPrefix(BackupStore.stagingPrefix(key: key)) })
        }
    }

    @Test(.enabled(if: geteuid() != 0), arguments: ["Preferences", "Application Support", "Containers"])
    func inaccessibleDiscoveryCannotReplacePendingQianwenData(folder: String) async throws {
        try await withQianwenBackup { f, key, previous in
            let app = InstalledApp(name: f.method.rawValue, bundleID: f.id, shortVersion: "1.2.26",
                                   buildVersion: "1.2.26.41", path: f.app, isMASApp: false, sparkleFeedURL: nil)
            let lock = ProcessInstallLock(url: f.home.appendingPathComponent("install.lock"))
            let pending = InputMethodDataBackup.snapshotDirectory(forKey: key, in: BackupStore.pendingBackupsRoot)
            let manifest = pending.appendingPathComponent("userdata.json")
            let blocked = f.home.appendingPathComponent("Library/" + folder)
            let fm = FileManager.default
            let container = f.home.appendingPathComponent("Library/Containers/" + f.id)
            try fm.createDirectory(at: container, withIntermediateDirectories: true)
            try await seedPendingProfile(f, key: key)
            #expect(await InstallCoordinator.settlePendingBackup(for: app, lock: lock) == .kept)
            let original = try Data(contentsOf: manifest)
            try f.write("next")
            try #require(chmod(blocked.path, folder == "Preferences" ? 0o100 : 0) == 0)
            defer { _ = chmod(blocked.path, 0o700) }
            if folder == "Preferences" {
                try #require(try Data(contentsOf: f.pref) == Data("next".utf8))
                #expect(throws: (any Error).self) { try fm.contentsOfDirectory(atPath: blocked.path) }
            }
            #expect(await !InputMethodDataBackup.stageCompleteSnapshot(
                bundleName: f.method.rawValue, bundleID: f.id, key: key, in: f.scratch))
            #expect(await InstallCoordinator.backUp(app, route: .vendor) == .failed)
            #expect(await InstallCoordinator.settlePendingBackup(for: app, lock: lock) == .kept)
            #expect(try Data(contentsOf: manifest) == original)
            #expect(try Data(contentsOf: previous) == Data("saved".utf8))
            try #require(chmod(blocked.path, 0o700) == 0)
            try await seedPendingProfile(f, key: key)
            #expect(await InstallCoordinator.settlePendingBackup(for: app, lock: lock) == .kept)
            let pref = pending.appendingPathComponent("Preferences-" + f.pref.lastPathComponent)
            #expect(try Data(contentsOf: pref) == Data("next".utf8))
            let words = pending.appendingPathComponent("Application_Support-QianwenIME/Qime/quick_phrases.json")
            #expect(try Data(contentsOf: words) == Data("next".utf8))
        }
    }

    @Test(arguments: ["redirect", "fileLink", "directoryPlist", "supportFile", "sanitized", "case"])
    func strictGenerationMustBeRestorable(defect: String) async throws {
        try await withQianwenBackup { f, key, previous in
            let app = InstalledApp(name: f.method.rawValue, bundleID: f.id, shortVersion: "1.2.26",
                                   buildVersion: "1.2.26.41", path: f.app, isMASApp: false, sparkleFeedURL: nil)
            let fm = FileManager.default
            let pending = InputMethodDataBackup.snapshotDirectory(forKey: key, in: BackupStore.pendingBackupsRoot)
            let manifest = pending.appendingPathComponent("userdata.json")
            try await seedPendingProfile(f, key: key)
            let original = try Data(contentsOf: manifest)
            let prefs = f.pref.deletingLastPathComponent()
            let parked = f.home.appendingPathComponent("parked")
            let source: URL
            switch defect {
            case "redirect": source = prefs
            case "supportFile": source = f.support
            default: source = f.pref
            }
            try fm.moveItem(at: source, to: parked)
            var extras: [URL] = []
            switch defect {
            case "redirect", "fileLink": try fm.createSymbolicLink(at: source, withDestinationURL: parked)
            case "directoryPlist": try fm.createDirectory(at: source, withIntermediateDirectories: false)
            case "supportFile": try Data("file".utf8).write(to: source)
            default:
                // Distinct even on case-insensitive volumes. The stored
                // names differ only by case after sanitization.
                let stems = defect == "case" ? ["QA+one", "qa one"] : ["qa+one", "qa one"]
                for stem in stems {
                    let url = prefs.appendingPathComponent(f.id + "." + stem + ".plist")
                    try Data(stem.utf8).write(to: url)
                    extras.append(url)
                }
            }
            #expect(await !InputMethodDataBackup.stageCompleteSnapshot(
                bundleName: f.method.rawValue, bundleID: f.id, key: key, in: f.scratch))
            #expect(await InstallCoordinator.backUp(app, route: .vendor) == .failed)
            #expect(try Data(contentsOf: manifest) == original)
            #expect(try Data(contentsOf: previous) == Data("saved".utf8))
            for item in extras.isEmpty ? [source] : extras { try fm.removeItem(at: item) }
            try fm.moveItem(at: parked, to: source)
            try f.write("retry")
            try await seedPendingProfile(f, key: key)
            let restored = try await InputMethodDataBackup.prepareRestore(
                from: pending, in: f.scratch, method: f.method, bundleID: f.id)
            #expect(restored.items.count == 2)
            #expect(try Data(contentsOf: pending.appendingPathComponent("Preferences-" + f.pref.lastPathComponent))
                == Data("retry".utf8))
        }
    }

    @Test func aListedPreferenceWithAMissingLinkTargetIsNotAbsent() async throws {
        try await withSnapshot(.qianwen) { f in
            let prefs = f.pref.deletingLastPathComponent()
            try FileManager.default.removeItem(at: f.pref)
            try FileManager.default.createSymbolicLink(at: f.pref, withDestinationURL: f.home.appendingPathComponent("missing"))
            let names = try FileManager.default.contentsOfDirectory(atPath: prefs.path)
            try #require(names.contains(f.pref.lastPathComponent))
            try #require(!FileManager.default.fileExists(atPath: f.pref.path))
            #expect(await !InputMethodDataBackup.stageCompleteSnapshot(
                bundleName: f.method.rawValue, bundleID: f.id, key: "blocked", in: f.scratch))
        }
    }

    @Test(.enabled(if: geteuid() != 0), arguments: [InputMethodHandoff.Method.doubao, .weType])
    func bestEffortSnapshotsStillCollectTheReadableDictionary(method: InputMethodHandoff.Method) async throws {
        try await withSnapshot(method) { f in
            let prefs = f.pref.deletingLastPathComponent()
            try #require(chmod(prefs.path, 0o100) == 0)
            defer { _ = chmod(prefs.path, 0o700) }
            let sources = InputMethodDataBackup.locations(bundleName: method.rawValue, bundleID: f.id)
            #expect(sources.map { $0.original.path } == [f.support.path])
        }
    }

    @Test func genuinelyAbsentPreferencesPermitACompleteQianwenSnapshot() async throws {
        try await withSnapshot(.qianwen) { f in
            try FileManager.default.removeItem(at: f.pref.deletingLastPathComponent())
            #expect(await InputMethodDataBackup.stageCompleteSnapshot(
                bundleName: f.method.rawValue, bundleID: f.id, key: "empty", in: f.scratch))
            let words = f.scratch.appendingPathComponent("UserData/Application_Support-QianwenIME/Qime/quick_phrases.json")
            #expect(try Data(contentsOf: words) == Data("current".utf8))
        }
    }

    @Test(.enabled(if: geteuid() != 0), arguments: [true, false])
    func aSkippedDescendantCannotBecomeAPendingQianwenBackup(directory: Bool) async throws {
        try await withQianwenBackup { f, key, previous in
            let app = InstalledApp(name: f.method.rawValue, bundleID: f.id, shortVersion: "1.2.26",
                                   buildVersion: "1.2.26.41", path: f.app, isMASApp: false, sparkleFeedURL: nil)
            let lock = ProcessInstallLock(url: f.home.appendingPathComponent("install.lock"))
            let pending = InputMethodDataBackup.snapshotDirectory(forKey: key, in: BackupStore.pendingBackupsRoot)
            let blocked = directory ? f.words.deletingLastPathComponent() : f.words
            try #require(chmod(blocked.path, 0) == 0)
            defer { _ = chmod(blocked.path, 0o700) }
            #expect(await !InputMethodDataBackup.stageCompleteSnapshot(
                bundleName: f.method.rawValue, bundleID: f.id, key: key, in: f.scratch))
            #expect(await InstallCoordinator.backUp(app, route: .vendor) == .failed)
            #expect(await InstallCoordinator.settlePendingBackup(for: app, lock: lock) == .none)
            #expect(!FileManager.default.fileExists(atPath: pending.deletingLastPathComponent().path))
            #expect(try Data(contentsOf: previous) == Data("saved".utf8))
            try #require(chmod(blocked.path, 0o700) == 0)
            try await seedPendingProfile(f, key: key)
            #expect(await InstallCoordinator.settlePendingBackup(for: app, lock: lock) == .kept)
            let words = pending.appendingPathComponent("Application_Support-QianwenIME/Qime/quick_phrases.json")
            #expect(try Data(contentsOf: words) == Data("current".utf8))
        }
    }

    @Test(.enabled(if: geteuid() != 0))
    func outboxCopyCannotSilentlyDropTheDictionaryBeforePreparation() async throws {
        try await withQianwenBackup { f, key, previous in
            let live = f.app.appendingPathComponent("Contents/live")
            try Data("unchanged".utf8).write(to: live)
            try #require(chmod(previous.path, 0) == 0)
            defer { _ = chmod(previous.path, 0o600) }
            do {
                try await BackupStore.restoreReportingUserData(forKey: key, over: f.app)
                Issue.record("Expected the outbox snapshot copy to fail")
            } catch BackupStore.BackupError.copyFailed(let path) {
                #expect(path == InputMethodDataBackup.snapshotDirectory(forKey: key).path)
            }
            #expect(try Data(contentsOf: live) == Data("unchanged".utf8))
            try f.verifyCurrent()
        }
    }

    @Test(.enabled(if: geteuid() != 0), arguments: [true, false])
    func restoreRejectsUnreadableSnapshotDescendants(directory: Bool) async throws {
        for method in InputMethodHandoff.Method.allCases {
            try await withSnapshot(method) { f in
                let saved = f.snapshot.appendingPathComponent("Application_Support-" + f.support.lastPathComponent)
                let words = saved.appendingPathComponent(method == .qianwen ? "Qime/quick_phrases.json" : "EngineUserDict/words")
                let blocked = directory ? words.deletingLastPathComponent() : words
                try #require(chmod(blocked.path, 0) == 0)
                defer { _ = chmod(blocked.path, 0o700) }
                await #expect(throws: InputMethodDataBackup.UnavailableSnapshot.self) { try await f.prepare() }
                try f.verifyCurrent()
                try #require(chmod(blocked.path, 0o700) == 0)
                #expect(try Data(contentsOf: words) == Data("saved".utf8))
            }
        }
    }

    @Test func detachesOnlyKnownPendingDownloadsFromTheRestoredCopy() async throws {
        for method in [InputMethodHandoff.Method.doubao, .weType] {
            try await withSnapshot(method) { f in
                let plan = try await f.prepare()
                try f.verifyCurrent()
                try plan.exchange(over: f.app, check: {}, finish: {})
                #expect(try Data(contentsOf: f.words) == Data("saved".utf8))
                #expect(try Data(contentsOf: f.pref) == Data("saved".utf8))
                let nested = f.support.appendingPathComponent("EngineUserDict/Updates")
                #expect(try Data(contentsOf: nested) == Data("saved".utf8))
                let saved = f.snapshot.appendingPathComponent("Application_Support-\(method.rawValue)/Updates/DownloadSessions/installer")
                #expect(try Data(contentsOf: saved) == Data("saved".utf8))
                if method == .doubao {
                    #expect(!FileManager.default.fileExists(atPath: f.cache.path))
                } else {
                    #expect(try Data(contentsOf: f.cache) == Data("saved".utf8))
                }
            }
        }
    }

    @Test func qianwenRestoreDropsOnlyTheStagedUpdaterAndCanReverseTheExchange() async throws {
        try await withSnapshot(.qianwen) { f in
            let plan = try await f.prepare()
            let saved = f.snapshot.appendingPathComponent("Application_Support-QianwenIME")
            let pending = ["updates/pending-install.json", "updates/silent-install-session.json", "updates/installer.dmg"]
            try f.verifyCurrent()
            for path in pending {
                #expect(try Data(contentsOf: saved.appendingPathComponent(path)) == Data("saved".utf8))
            }
            do {
                try plan.exchange(over: f.app, check: {
                    #expect(!FileManager.default.fileExists(atPath: f.support.appendingPathComponent("updates").path))
                    #expect(try Data(contentsOf: f.words) == Data("saved".utf8))
                    throw CancellationError()
                }, finish: {})
                Issue.record("Expected cancellation")
            } catch is CancellationError {}
            try f.verifyCurrent()
            for path in pending {
                #expect(try Data(contentsOf: f.support.appendingPathComponent(path)) == Data("current".utf8))
            }
            try plan.exchange(over: f.app, check: {}, finish: {})
            #expect(!FileManager.default.fileExists(atPath: f.support.appendingPathComponent("updates").path))
            for file in f.profileFiles { #expect(try Data(contentsOf: file) == Data("saved".utf8)) }
            if try f.home.resourceValues(forKeys: [.volumeSupportsCaseSensitiveNamesKey]).volumeSupportsCaseSensitiveNames == true {
                #expect(try Data(contentsOf: f.support.appendingPathComponent("Updates/keep")) == Data("saved".utf8))
            }
            for path in pending {
                #expect(try Data(contentsOf: saved.appendingPathComponent(path)) == Data("saved".utf8))
            }
        }
    }

    @Test func vendorStagingDuringRotationLeavesTheOriginalAndVendorDataIntact() async throws {
        for (staging, restoring) in [(".Contents.update", false), ("Contents_update", true)] {
            try await withSnapshot(.qianwen) { f in
                let files = FileManager.default
                let original = f.app.appendingPathComponent("Contents/original")
                let incoming = f.scratch.appendingPathComponent("Incoming.app")
                let vendor = f.app.appendingPathComponent(staging)
                let marker = vendor.appendingPathComponent("payload")
                try Data("app".utf8).write(to: original)
                try files.createDirectory(at: incoming.appendingPathComponent("Contents"), withIntermediateDirectories: true)
                let data = restoring ? try await f.prepare() : nil
                let words = f.words
                do {
                    _ = try await InPlaceSwap.$preExchangeCheck.withValue({
                        if restoring, try Data(contentsOf: words) != Data("saved".utf8) { return }
                        try FileManager.default.createDirectory(at: vendor, withIntermediateDirectories: false)
                        try Data("vendor".utf8).write(to: marker)
                    }) {
                        try await InPlaceSwap.rotateContents(newApp: incoming, over: f.app, restoringData: data)
                    }
                    Issue.record("Rotated while a vendor update was in flight")
                } catch InPlaceSwap.SwapError.notReplaceable(let reason) {
                    #expect(reason.contains(staging))
                }
                #expect(try Data(contentsOf: original) == Data("app".utf8))
                #expect(try Data(contentsOf: marker) == Data("vendor".utf8))
                #expect(!files.fileExists(atPath: f.app.appendingPathComponent(InPlaceSwap.rotationStagedName).path))
                try f.verifyCurrent()
            }
        }
    }

    @Test func refusalAndFailedRotationReturnEveryOriginal() async throws {
        try await withSnapshot { f in
            let plan = try await f.prepare()
            for refuse in [true, false] {
                do {
                    try plan.exchange(over: f.app, check: {
                        #expect(try Data(contentsOf: f.words) == Data("saved".utf8))
                        if refuse { throw Failure.blocked }
                    }, finish: {
                        #expect(!refuse)
                        throw Failure.blocked
                    })
                    Issue.record("Expected exchange failure")
                } catch Failure.blocked {}
                try f.verifyCurrent()
            }
            try FileManager.default.removeItem(at: try #require(plan.items.last).staged)
            #expect(throws: InputMethodDataBackup.UnavailableSnapshot.self) { try plan.exchange(over: f.app, check: {}, finish: {}) }
            try f.verifyCurrent()
        }
    }

    @Test(.enabled(if: geteuid() != 0))
    func noQianwenSnapshotRequiresProvenAbsenceAtPreparationAndExchange() async throws {
        try await withSnapshot(.qianwen) { f in
            try FileManager.default.removeItem(at: f.support)
            try FileManager.default.removeItem(at: f.pref)
            let empty = try await InputMethodDataBackup.prepareRestore(
                from: nil, in: f.scratch, method: f.method, bundleID: f.id)
            #expect(try empty.exchange(over: f.app, check: {}, finish: { true }))
            let prefs = f.pref.deletingLastPathComponent()
            try Data("late".utf8).write(to: f.pref)
            try #require(chmod(prefs.path, 0o100) == 0)
            defer { _ = chmod(prefs.path, 0o700) }
            await #expect(throws: InputMethodDataBackup.UnavailableSnapshot.self) {
                try await InputMethodDataBackup.prepareRestore(
                    from: nil, in: f.scratch, method: f.method, bundleID: f.id)
            }
            #expect(throws: InputMethodDataBackup.UnavailableSnapshot.self) {
                try empty.exchange(over: f.app, check: {}, finish: { Issue.record("Must not commit") })
            }
            #expect(try Data(contentsOf: f.pref) == Data("late".utf8))
        }
    }

    @Test func noSnapshotCannotOverwriteOrDowngradeOntoLiveData() async throws {
        try await withSnapshot { f in
            await #expect(throws: InputMethodDataBackup.UnavailableSnapshot.self) {
                try await InputMethodDataBackup.prepareRestore(
                    from: nil, in: f.scratch, method: f.method, bundleID: f.id)
            }
            try f.verifyCurrent()
            try FileManager.default.removeItem(at: f.support)
            try FileManager.default.removeItem(at: f.pref)
            let plan = try await InputMethodDataBackup.prepareRestore(
                from: nil, in: f.scratch, method: f.method, bundleID: f.id)
            try Data("preference only".utf8).write(to: f.pref)
            #expect(throws: InputMethodDataBackup.UnavailableSnapshot.self) {
                try plan.exchange(over: f.app, check: {}, finish: {})
            }
            try f.write("current")
            #expect(throws: InputMethodDataBackup.UnavailableSnapshot.self) {
                try plan.exchange(over: f.app, check: {}, finish: {})
            }
            try f.verifyCurrent()
        }
    }

    @Test func failedReversalKeepsTheOriginalForRecovery() async throws {
        try await withSnapshot { f in
            let plan = try await f.prepare()
            do {
                _ = try plan.exchange(over: f.app, check: {
                    try FileManager.default.removeItem(at: f.support)
                    throw Failure.blocked
                }, finish: { Issue.record("Must not commit") })
            } catch let error as InputMethodDataBackup.PreparedRestore.RecoveryRequired {
                #expect(error.names == ["Application_Support-DoubaoIme"])
                let original = error.directory.appendingPathComponent("Application_Support-DoubaoIme/EngineUserDict/words")
                #expect(try Data(contentsOf: original) == Data("current".utf8))
                #expect(try Data(contentsOf: f.pref) == Data("current".utf8))
                return
            }
            Issue.record("Expected the remaining originals to be reported")
        }
    }

    @Test func rejectsNoncanonicalParentsAndDuplicatePreferenceAliases() async throws {
        for duplicate in [false, true] {
            try await withSnapshot { f in
                let file = f.snapshot.appendingPathComponent("userdata.json")
                var manifest = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
                var entries = try #require(manifest["entries"] as? [[String: String]])
                var entry = try #require(entries.first { $0["originalPath"] == f.pref.path })
                let original = try #require(entry["storedName"])
                let from = duplicate ? "doubaoime" : "Preferences"
                let to = duplicate ? "DoubaoIme" : "preferences"
                entry["originalPath"] = f.pref.path.replacingOccurrences(of: from, with: to)
                let stored = original.replacingOccurrences(of: from, with: to)
                entry["storedName"] = stored
                let alias = f.snapshot.appendingPathComponent(stored)
                if !FileManager.default.fileExists(atPath: alias.path) {
                    try Data("stale".utf8).write(to: alias)
                }
                if !duplicate { entries.removeAll { $0["originalPath"] == f.pref.path } }
                entries.append(entry)
                manifest["entries"] = entries
                try JSONSerialization.data(withJSONObject: manifest).write(to: file)
                await #expect(throws: InputMethodDataBackup.UnavailableSnapshot.self) { try await f.prepare() }
                try f.verifyCurrent()
            }
        }
    }

    @Test func aLegacySnapshotCannotStartANewExchange() async throws {
        try await withSnapshot { f in
            let leaf = "org.example.DoubaoImeSogou.plist"
            let live = f.pref.deletingLastPathComponent().appendingPathComponent(leaf)
            try Data("current".utf8).write(to: live)
            let file = f.snapshot.appendingPathComponent("userdata.json")
            let manifest = try String(contentsOf: file, encoding: .utf8)
            try manifest.replacingOccurrences(of: f.pref.lastPathComponent, with: leaf)
                .write(to: file, atomically: true, encoding: .utf8)
            try FileManager.default.moveItem(at: f.snapshot.appendingPathComponent("Preferences-" + f.pref.lastPathComponent),
                                             to: f.snapshot.appendingPathComponent("Preferences-" + leaf))
            await #expect(throws: InputMethodDataBackup.UnavailableSnapshot.self) { try await f.prepare() }
            await #expect(throws: com_sogou_inputmethod_sogou.UnsafeRestore.self) {
                try await InputMethodDataBackup.restoreReporting(forKey: "test", from: f.snapshot,
                                                                  bundleName: f.method.rawValue, bundleID: f.id)
            }
            try f.verifyCurrent()
            #expect(try Data(contentsOf: live) == Data("current".utf8))
        }
    }

    enum LegacyExchange: CaseIterable {
        case untouched, swapped, committed, unrelated, redirected, replacedLive, replacedParked
    }

    @Test(arguments: LegacyExchange.allCases)
    func recoversPublishedLegacyPreference(_ state: LegacyExchange) async throws {
        try await withSnapshot { f in
            typealias Plan = InputMethodDataBackup.PreparedRestore
            let fm = FileManager.default
            let plan = try await f.prepare()
            let (journal, directory) = try plan.publish(over: f.app)
            // Older builds also published name-only matches containing Sogou.
            // Supply that extra entry with real live and parked identities.
            let leaf = state == .unrelated ? "org.example.Sogou.plist" : "org.example.DoubaoImeSogou.plist"
            let parent = state == .redirected ? f.scratch.appendingPathComponent("Preferences")
                                             : f.pref.deletingLastPathComponent()
            try fm.createDirectory(at: parent, withIntermediateDirectories: true)
            let live = parent.appendingPathComponent(leaf)
            let parked = directory.appendingPathComponent("Preferences-" + leaf)
            try Data("current".utf8).write(to: live)
            try Data("saved".utf8).write(to: parked)
            let extra = Plan.Journal.Entry(target: live.path, stored: parked.lastPathComponent,
                                           original: try Plan.Identity.read(live),
                                           replacement: try #require(try Plan.Identity.read(parked)))
            let legacy = Plan.Journal(appPath: journal.appPath, bundleID: journal.bundleID,
                                      before: journal.before, after: journal.after, entries: journal.entries + [extra])
            try JSONEncoder().encode(legacy).write(to: directory.appendingPathComponent("restore.json"), options: .atomic)
            for entry in legacy.entries {
                if state == .untouched && entry.target != f.support.path { continue }
                try #require(renamex_np(directory.appendingPathComponent(entry.stored).path,
                                        entry.target, UInt32(RENAME_SWAP)) == 0)
            }
            #expect(try Data(contentsOf: f.words) == Data("saved".utf8))
            switch state {
            case .unrelated, .redirected:
                #expect(throws: InputMethodDataBackup.UnavailableSnapshot.self) {
                    try InputMethodDataBackup.recoverRestore(in: f.app)
                }
                #expect(try Data(contentsOf: f.words) == Data("saved".utf8))
                #expect(try Data(contentsOf: live) == Data("saved".utf8))
                #expect(try Data(contentsOf: parked) == Data("current".utf8))
                return
            case .replacedLive, .replacedParked:
                let changed = state == .replacedLive ? live : parked
                try Data("later".utf8).write(to: changed, options: .atomic)
                for _ in 0..<2 {
                    #expect(throws: Plan.RecoveryRequired.self) { try InputMethodDataBackup.recoverRestore(in: f.app) }
                    #expect(try Data(contentsOf: changed) == Data("later".utf8))
                    #expect(try Data(contentsOf: f.words) == Data("current".utf8))
                }
                return
            case .untouched:
                try Data("later".utf8).write(to: live, options: .atomic)
            case .committed:
                _ = try fm.replaceItemAt(f.app.appendingPathComponent("Contents"),
                                         withItemAt: f.app.appendingPathComponent(InPlaceSwap.rotationStagedName),
                                         backupItemName: InPlaceSwap.rotationBackupName)
            case .swapped: break
            }
            try InputMethodDataBackup.recoverRestore(in: f.app)
            try InputMethodDataBackup.recoverRestore(in: f.app)
            #expect(!fm.fileExists(atPath: directory.path))
            let expected = state == .committed ? "saved" : "current"
            #expect(try Data(contentsOf: f.words) == Data(expected.utf8))
            #expect(try Data(contentsOf: live) == Data((state == .untouched ? "later" : expected).utf8))
            let fresh = InputMethodDataBackup.locations(bundleName: f.method.rawValue, bundleID: f.id)
            #expect(!fresh.contains { $0.original.path == live.path })
        }
    }

    @Test func launchRecoversOnlyTheIncompleteDataExchange() async throws {
        for landed in [false, true] {
            try await withSnapshot { f in
                let plan = try await f.prepare()
                let (journal, directory) = try plan.publish(over: f.app)
                let app = InstalledApp(name: f.method.rawValue, bundleID: f.id, shortVersion: nil, buildVersion: nil,
                                       path: f.app, isMASApp: false, sparkleFeedURL: nil)
                let result = UpdateResult(app: app, remote: nil, status: .upToDate)
                #expect(InstallCoordinator.processRefusal(for: result, route: .vendor, processes: { [] }) != nil)
                for entry in journal.entries {
                    try #require(renamex_np(directory.appendingPathComponent(entry.stored).path,
                                            entry.target, UInt32(RENAME_SWAP)) == 0)
                    if !landed { break }
                }
                #expect(try Data(contentsOf: f.words) == Data("saved".utf8))
                let claim = try #require(InputMethodHandoff.RestoreClaim([f.app]))
                let lock = ProcessInstallLock(url: f.home.appendingPathComponent("install.lock"))
                let swept = await InPlaceSwap.recoverInterruptedSwaps(in: f.app.deletingLastPathComponent(), lock: lock)
                claim.release()
                #expect(!swept)
                #expect(try Data(contentsOf: f.words) == Data("saved".utf8))
                #expect(FileManager.default.fileExists(atPath: directory.path))
                if landed {
                    let staged = f.app.appendingPathComponent(InPlaceSwap.rotationStagedName)
                    _ = try FileManager.default.replaceItemAt(f.app.appendingPathComponent("Contents"),
                                                             withItemAt: staged, backupItemName: InPlaceSwap.rotationBackupName)
                } else {
                    // The preference was never exchanged. Preserve a later
                    // write even though it changed the live file's identity.
                    try Data("later".utf8).write(to: f.pref, options: .atomic)
                }
                try InputMethodDataBackup.recoverRestore(in: f.app)
                try InputMethodDataBackup.recoverRestore(in: f.app)
                #expect(InstallCoordinator.processRefusal(for: result, route: .vendor, processes: { [] }) == nil)
                #expect(!FileManager.default.fileExists(atPath: directory.path))
                if landed {
                    #expect(try Data(contentsOf: f.words) == Data("saved".utf8))
                    #expect(try Data(contentsOf: f.pref) == Data("saved".utf8))
                } else {
                    #expect(try Data(contentsOf: f.words) == Data("current".utf8))
                    #expect(try Data(contentsOf: f.cache) == Data("current".utf8))
                    #expect(try Data(contentsOf: f.pref) == Data("later".utf8))
                }
            }
        }
    }

    @Test func refusesRedirectedJournalBeforeQuitAndBeforeCreation() async throws {
        for redirectEarly in [true, false] {
            try await withSnapshot { f in
                let manager = FileManager.default
                let parent = f.home.appendingPathComponent("Library/Application Support/DuoUpdater")
                let other = f.home.appendingPathComponent("Unrelated")
                try manager.createDirectory(at: other, withIntermediateDirectories: false)
                let prepared = redirectEarly ? nil : try await f.prepare()
                try manager.createSymbolicLink(at: parent, withDestinationURL: other)
                #expect(throws: InputMethodDataBackup.UnavailableSnapshot.self) {
                    try InputMethodDataBackup.checkJournalAvailability(.doubao)
                }
                if let prepared {
                    #expect(throws: InputMethodDataBackup.UnavailableSnapshot.self) {
                        try prepared.exchange(over: f.app, check: {}, finish: { Issue.record("Must not commit") })
                    }
                } else {
                    await #expect(throws: InputMethodDataBackup.UnavailableSnapshot.self) { try await f.prepare() }
                }
                #expect(try manager.contentsOfDirectory(atPath: other.path).isEmpty)
                try f.verifyCurrent()
            }
        }
    }

    @Test func refusesAPreferenceParentRedirectedWhileQuitting() async throws {
        try await withSnapshot { f in
            let plan = try await f.prepare()
            let parent = f.pref.deletingLastPathComponent()
            let other = f.home.appendingPathComponent("Elsewhere")
            try FileManager.default.moveItem(at: parent, to: other)
            try FileManager.default.createSymbolicLink(at: parent, withDestinationURL: other)
            #expect(throws: InputMethodDataBackup.UnavailableSnapshot.self) {
                try plan.exchange(over: f.app, check: {}, finish: { Issue.record("Must not commit") })
            }
            try f.verifyCurrent()
        }
    }

    @Test func rejectsMissingOrLinkedDictionaryBeforeWriting() async throws {
        try await withSnapshot { f in
            let source = f.snapshot.appendingPathComponent("Application_Support-DoubaoIme")
            try FileManager.default.removeItem(at: source)
            await #expect(throws: InputMethodDataBackup.UnavailableSnapshot.self) { try await f.prepare() }
            try FileManager.default.removeItem(at: f.scratch.appendingPathComponent("PreparedUserData"))
            try FileManager.default.createSymbolicLink(at: source, withDestinationURL: f.support)
            await #expect(throws: InputMethodDataBackup.UnavailableSnapshot.self) { try await f.prepare() }
            try f.verifyCurrent()
        }
    }
}
