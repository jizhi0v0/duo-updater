import Darwin
import Foundation

// The probe redirects the system location, signer and authorization UI.
// Save, selection, restore, profile journal and writer handshake are real.
public enum BaiduRestore {
    private enum Failure: Error { case backup, profile, selection, identity, refused, authorization, setupLock }
    private typealias Identity = BaiduBundleExchange.Identity
    private static let target = BaiduLab.target
    private static let root = BaiduLab.root
    private static let key = BackupStore.key(bundleID: BaiduLab.id, path: target)
    private static let words = root.appending(path: "Library/Application Support/BaiduInput/words")
    private static let preferences = root.appending(path: "Library/Preferences/\(BaiduLab.id).plist")
    private static let unrelated = [root.appending(path: "Library/Application Support/BaiduIM/words"),
                                    root.appending(path: "Library/Preferences/\(BaiduLab.id).installer.plist")]

    public static func run() async throws {
        guard InPlaceSwap.elevatedShellOverride != nil else { throw Failure.authorization }
        try await BackupStore.$rootOverride.withValue(root.appending(path: "store")) {
            try await BackupStore.$destinationOverride.withValue(.local) {
                try await InstallJournal.$rootOverride.withValue(root.appending(path: "journal")) {
                    try await InputMethodDataBackup.$homeOverride.withValue(root) {
                        try await exercise()
                    }
                }
            }
        }
    }

    private static func install(_ name: String) async throws {
        let files = FileManager.default
        if files.fileExists(atPath: target.path) { try files.removeItem(at: target) }
        try await BaiduLab.installFixture(name)
        for file in [words, preferences] + unrelated {
            try files.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data((name + file.lastPathComponent).utf8).write(to: file)
        }
    }

    private static func profile(_ name: String) throws -> Bool {
        try [words, preferences].allSatisfy { try Data(contentsOf: $0) == Data((name + $0.lastPathComponent).utf8) }
    }

    private static func hash(_ url: URL) throws -> String {
        guard let value = try SignatureVerifier.verifyCodeSignatureCapturingCdhash(appAt: url)
        else { throw Failure.identity }
        return value
    }

    private static func backup(_ version: String, _ build: String, before next: String?) async throws {
        let redirected = next == nil
        let app = InstalledApp(name: "BaiduIM", bundleID: BaiduLab.id, shortVersion: version,
                               buildVersion: build, path: target, isMASApp: false, sparkleFeedURL: nil)
        let lock = ProcessInstallLock(url: root.appending(path: "install.lock"))
        let outcome = await InstallCoordinator.backUp(app, route: .vendor)
        let settlement = await InstallCoordinator.settlePendingBackup(for: app, lock: lock)
        guard InputMethodHandoff.backupPermitsInstall(outcome, for: app) == !redirected,
              outcome == (redirected ? .failed : .saved), settlement == (redirected ? .none : .kept)
        else { throw Failure.backup }
        if let next {
            try await install(next)
            guard await BackupStore.settlePending(forKey: key) == .promoted else { throw Failure.backup }
        }
    }

    private static func retained(_ backup: BackupStore.Backup, withPreferences: Bool = true) throws -> [Data] {
        let folder = backup.bundlePath.deletingLastPathComponent()
        var paths = ["backup.json", "UserData/userdata.json", "UserData/Application_Support-BaiduInput/words"]
        if withPreferences { paths.append("UserData/Preferences-" + preferences.lastPathComponent) }
        return try [Data(hash(backup.bundlePath).utf8)] + paths.map { try Data(contentsOf: folder.appending(path: $0)) }
    }

    // Both generations have a real signed bundle and dictionary. One predates
    // the current preference file, the other lists a file lost after capture.
    private static func rejectIncomplete(_ selected: BackupStore.Backup, liveName: String, build: String) async throws {
        let contents = target.appending(path: "Contents")
        let missing = selected.bundlePath.deletingLastPathComponent()
            .appending(path: "UserData/Preferences-" + preferences.lastPathComponent)
        let snapshot = try retained(selected, withPreferences: false)
        let current = try hash(target)
        guard let outer = try Identity.read(target), let before = try Identity.read(contents),
              try Identity.read(missing) == nil, try hash(selected.bundlePath) != current
        else { throw Failure.identity }
        do {
            try await BackupStore.restoreReportingUserData(forKey: key, over: target, matching: selected)
            throw Failure.selection
        } catch is InputMethodDataBackup.UnavailableSnapshot {}
        guard BaiduWriter.attempts == 0, try Identity.read(target) == outer, try Identity.read(contents) == before,
              try hash(target) == current, SignatureVerifier.infoPlist(of: target)["CFBundleVersion"] as? String == build,
              try profile(liveName),
              try unrelated.allSatisfy({ try Data(contentsOf: $0) == Data((liveName + $0.lastPathComponent).utf8) }),
              try Identity.read(missing) == nil, try retained(selected, withPreferences: false) == snapshot,
              InputMethodDataBackup.pendingRestoreRefusal(.baidu) == nil else { throw Failure.profile }
    }

    private static func exercise() async throws {
        let files = FileManager.default
        BaiduWriter.reset()
        try await install("BaiduPrior")
        try files.removeItem(at: preferences)
        try await backup("5.7", "5.7.0.16", before: "BaiduOld")
        guard let stale = BackupStore.backup(forKey: key) else { throw Failure.backup }
        try await rejectIncomplete(stale, liveName: "BaiduOld", build: "6.0.3.66")
        let prior = try hash(stale.bundlePath)
        let saved = try hash(target)
        try await backup("6.0", "6.0.3.66", before: "BaiduNew")
        guard let selected = BackupStore.backup(forKey: key), try hash(selected.bundlePath) == saved,
              saved != prior else { throw Failure.selection }
        let snapshot = try retained(selected)
        let current = try hash(target)
        let contents = target.appending(path: "Contents")
        guard saved != current, let outer = try Identity.read(target), let before = try Identity.read(contents)
        else { throw Failure.identity }

        func verify(applied: Bool) throws {
            guard let currentOuter = try Identity.read(target), (currentOuter != outer) == applied, let live = try Identity.read(contents),
                  (live != before) == applied, try hash(target) == (applied ? saved : current),
                  SignatureVerifier.infoPlist(of: target)["CFBundleVersion"] as? String == (applied ? "6.0.3.66" : "6.2.1.9"),
                  try profile(applied ? "BaiduOld" : "BaiduNew"),
                  try unrelated.allSatisfy({ try Data(contentsOf: $0) == Data(("BaiduNew" + $0.lastPathComponent).utf8) }),
                  try retained(selected) == snapshot,
                  InputMethodDataBackup.pendingRestoreRefusal(.baidu) == nil else { throw Failure.profile }
        }

        // Make the first entry independently restorable. A per-entry refusal
        // would overwrite it before reaching the protected Baidu profile.
        let legacy = root.appending(path: "Legacy")
        try files.copyItem(at: selected.bundlePath.deletingLastPathComponent().appending(path: "UserData"), to: legacy)
        let manifest = legacy.appending(path: "userdata.json")
        var object = try JSONSerialization.jsonObject(with: Data(contentsOf: manifest)) as! [String: Any]
        let entries = object["entries"] as! [[String: String]]
        let leading = unrelated[1]
        let name = "Preferences-" + leading.lastPathComponent
        let first = ["originalPath": leading.path, "storedName": name]
        try Data("legacy".utf8).write(to: legacy.appending(path: name))
        guard entries.count == 2 else { throw Failure.profile }
        for owner in [true, false] {
            for group in owner ? [[], entries] : entries.map({ [$0] }) {
                object["entries"] = [first] + group
                try JSONSerialization.data(withJSONObject: object).write(to: manifest)
                do {
                    if owner {
                        _ = try await InputMethodDataBackup.restore(forKey: key, from: legacy,
                            bundleName: "BaiduIM", bundleID: BaiduLab.id)
                    } else {
                        _ = try await InputMethodDataBackup.restore(forKey: key, from: legacy)
                    }
                    throw Failure.profile
                } catch is InputMethodDataBackup.UnavailableSnapshot {}
                try verify(applied: false)
            }
        }
        object["entries"] = [first]
        try JSONSerialization.data(withJSONObject: object).write(to: manifest)
        let restored = try await InputMethodDataBackup.restore(forKey: key, from: legacy)
        guard restored.count == 1, try Data(contentsOf: leading) == Data("legacy".utf8) else { throw Failure.profile }
        try Data(("BaiduNew" + leading.lastPathComponent).utf8).write(to: leading)
        try verify(applied: false)
        print("CASE baidu-legacy-refusal")

        let archived = selected.bundlePath.deletingLastPathComponent()
            .appending(path: "UserData/Preferences-" + preferences.lastPathComponent)
        let parked = root.appending(path: "parked-preference")
        try files.moveItem(at: archived, to: parked)
        try await rejectIncomplete(selected, liveName: "BaiduNew", build: "6.2.1.9")
        try files.moveItem(at: parked, to: archived)
        try verify(applied: false)
        print("CASE baidu-restore-incomplete")

        // A redirected profile must neither publish a new generation nor
        // receive the selected generation's data, even with the same bytes.
        let support = words.deletingLastPathComponent()
        let redirected = root.appending(path: "redirected")
        try files.moveItem(at: support, to: redirected)
        try files.createSymbolicLink(at: support, withDestinationURL: redirected)
        try await backup("6.2", "6.2.1.9", before: nil)
        do {
            try await BackupStore.restoreReportingUserData(forKey: key, over: target, matching: selected)
            throw Failure.selection
        } catch is InputMethodDataBackup.UnavailableSnapshot {}
        guard try files.destinationOfSymbolicLink(atPath: support.path) == redirected.path else { throw Failure.profile }
        try verify(applied: false)
        try files.removeItem(at: support)
        try files.moveItem(at: redirected, to: support)
        do {
            try await BackupStore.restoreReportingUserData(forKey: key, over: target, matching: stale)
            throw Failure.selection
        } catch BackupStore.BackupError.backupChanged {}
        try verify(applied: false)
        guard BaiduWriter.attempts == 0 else { throw Failure.authorization }
        print("CASE baidu-backup-generations")

        BaiduWriter.reset(.cancel)
        do {
            try await BackupStore.restoreReportingUserData(forKey: key, over: target, matching: selected)
            throw Failure.authorization
        } catch is AuthorizationDeclinedError {}
        try BaiduWriter.verify(applied: false)
        try verify(applied: false)
        print("CASE baidu-restore-declined")

        BaiduWriter.reset()
        do {
            _ = try await InPlaceSwap.$preExchangeCheck.withValue({
                if try profile("BaiduOld"), InputMethodDataBackup.pendingRestoreRefusal(.baidu) != nil {
                    throw Failure.refused
                }
            }) {
                try await BackupStore.restoreReportingUserData(forKey: key, over: target, matching: selected)
            }
            throw Failure.authorization
        } catch Failure.refused {}
        try BaiduWriter.verify(applied: false)
        try verify(applied: false)
        print("CASE baidu-restore-refusal")

        BaiduWriter.reset()
        try await BaiduLab.withRestoreWriter {
            _ = try await BackupStore.restoreReportingUserData(forKey: key, over: target, matching: selected)
        }
        try BaiduWriter.verify(applied: false)
        try verify(applied: false)
        print("CASE baidu-restore-writer")

        BaiduWriter.reset()
        let outcome = try await BackupStore.restoreReportingUserData(forKey: key, over: target, matching: selected)
        guard outcome.userData == .restored(2), outcome.inputMethodBuild == "6.0.3.66" else { throw Failure.selection }
        try BaiduWriter.verify(applied: true)
        try verify(applied: true)
        print("CASE baidu-restore-pair")

        try await install("BaiduNew")
        for commit in [false, true] {
            try await recover(selected, commit: commit)
            guard try retained(selected) == snapshot,
                  try unrelated.allSatisfy({ try Data(contentsOf: $0) == Data(("BaiduNew" + $0.lastPathComponent).utf8) })
            else { throw Failure.profile }
        }
        print("CASE baidu-recovery")
    }

    // Recreate the crash boundary after the profile exchange and before
    // Duo hears whether the privileged writer committed the bundle.
    private static func recover(_ selected: BackupStore.Backup, commit: Bool) async throws {
        let files = FileManager.default
        let scratch = root.appending(path: UUID().uuidString)
        try files.createDirectory(at: scratch, withIntermediateDirectories: false)
        defer { try? files.removeItem(at: scratch) }
        let stage = scratch.appending(path: "BaiduIM.app")
        try files.copyItem(at: selected.bundlePath, to: stage)
        let contents = target.appending(path: "Contents")
        let incoming = stage.appending(path: "Contents")
        let current = try hash(target)
        let saved = try hash(stage)
        guard current != saved, try profile("BaiduNew"),
              let outer = try Identity.read(target), let replacement = try Identity.read(stage),
              let before = try Identity.read(contents), let after = try Identity.read(incoming)
        else { throw Failure.identity }
        let plan = try await InputMethodDataBackup.prepareRestore(
            from: selected.bundlePath.deletingLastPathComponent().appending(path: "UserData"),
            in: scratch, method: .baidu, bundleID: BaiduLab.id)
        let parent = target.deletingLastPathComponent()
        let lock = ProcessInstallLock(url: root.appending(path: "recovery.lock"))
        let pending = InputMethodDataBackup.PreparedRestore.pending(.baidu, home: root)
        do {
            // The writer locks both directories, so a sweep must defer
            // whichever one currently occupies the registered path.
            let descriptors = [target, stage].map { open($0.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC) }
            defer { for fd in descriptors where fd >= 0 { close(fd) } }
            guard descriptors.allSatisfy({ $0 >= 0 && flock($0, LOCK_EX | LOCK_NB) == 0 }) else { throw Failure.setupLock }
            let (journal, directory) = try plan.publish(over: target, stagedContents: incoming)
            guard journal.entries.count == 2, directory.path == pending.path else { throw Failure.profile }
            for entry in journal.entries {
                guard renamex_np(directory.appending(path: entry.stored).path, entry.target, UInt32(RENAME_SWAP)) == 0
                else { throw Failure.profile }
            }
            let metadata = pending.appending(path: "restore.json")
            let recorded = try Data(contentsOf: metadata)
            func deferred() async throws {
                guard await !InPlaceSwap.recoverInterruptedSwaps(in: parent, lock: lock),
                      try Data(contentsOf: metadata) == recorded, try profile("BaiduOld"),
                      try journal.entries.allSatisfy({
                          try Identity.read(pending.appending(path: $0.stored)) == $0.original
                      }) else { throw Failure.profile }
            }
            try await deferred()
            if commit {
                guard renamex_np(stage.path, target.path, UInt32(RENAME_SWAP)) == 0 else { throw Failure.identity }
                try await deferred()
            }
        }
        guard await InPlaceSwap.recoverInterruptedSwaps(in: parent, lock: lock),
              try Identity.read(target) == (commit ? replacement : outer),
              try Identity.read(contents) == (commit ? after : before),
              try hash(target) == (commit ? saved : current),
              try profile(commit ? "BaiduOld" : "BaiduNew"),
              try Identity.read(pending) == nil, InputMethodDataBackup.pendingRestoreRefusal(.baidu) == nil
        else { throw Failure.profile }
    }
}
