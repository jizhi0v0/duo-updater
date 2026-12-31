import Foundation

// The probe redirects the system location, signer and authorization UI.
// Save, selection, restore, profile journal and writer handshake are real.
public enum BaiduRestore {
    private enum Failure: Error { case backup, profile, selection, identity, refused, authorization }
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

    private static func retained(_ backup: BackupStore.Backup) throws -> [Data] {
        let folder = backup.bundlePath.deletingLastPathComponent()
        let paths = ["backup.json", "UserData/userdata.json", "UserData/Application_Support-BaiduInput/words",
                     "UserData/Preferences-" + preferences.lastPathComponent]
        return try [Data(hash(backup.bundlePath).utf8)] + paths.map { try Data(contentsOf: folder.appending(path: $0)) }
    }

    private static func exercise() async throws {
        let files = FileManager.default
        BaiduWriter.reset()
        try await install("BaiduPrior")
        try await backup("5.7", "5.7.0.16", before: "BaiduOld")
        guard let stale = BackupStore.backup(forKey: key) else { throw Failure.backup }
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
        let outcome = try await BackupStore.restoreReportingUserData(forKey: key, over: target, matching: selected)
        guard outcome.userData == .restored(2), outcome.inputMethodBuild == "6.0.3.66" else { throw Failure.selection }
        try BaiduWriter.verify(applied: true)
        try verify(applied: true)
        print("CASE baidu-restore-pair")
    }
}
