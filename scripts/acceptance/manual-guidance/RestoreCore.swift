
extension InputMethodHandoff {
    public static func restoreInstances(_ app: InstalledApp) -> [pid_t] {
        if ProbeOS.state.withLock({ $0.restore == .ambiguous }) { return [getpid(), getpid() + 1] }
        return ProbeOS.instances(of: app)
    }

    public static func restoreReadback(_ result: UpdateResult) -> [InstalledApp] {
        // The first rescan can already see the vendor's newer build.
        if ProbeOS.state.withLock({ $0.restore == .updatedBeforeRescan }) { return [result.app] }
        let info = ProbeOS.info(of: result.app.path)
        guard let build = info[ProbeOS.product.buildKey] as? String else { return [] }
        return [InstalledApp(name: ProbeOS.product.executable, bundleID: info["CFBundleIdentifier"] as? String,
                             shortVersion: info["CFBundleShortVersionString"] as? String, buildVersion: build,
                             path: result.app.path, isMASApp: false, sparkleFeedURL: nil)]
    }

    public enum RestoreCase: Sendable {
        case absent, unreadable, beforeRotation, duringRotation, afterRotation, latePreference, redirected
        case ambiguous, damagedAfterQuit, damagedAfterSwap, redirectedBeforeQuit, updatedBeforeRescan
        case running, stopped, cli, permission, settings, updater, relaunched, cancellation, missing, lateWriter, weType
    }
}

extension ProbeOS {
    static var support: URL { root.appendingPathComponent("Library/Application Support/" + product.executable) }
    static var words: URL { support.appendingPathComponent("EngineUserDict/words") }
    static var download: URL { support.appendingPathComponent("Updates/DownloadSessions/package") }
    static var preference: URL { root.appendingPathComponent("Library/Preferences/" + product.bundleID + ".plist") }
}

extension InputMethodHandoff.Request {
    public static func checkRestore(
        _ scenario: InputMethodHandoff.RestoreCase,
        prepare: @MainActor (UpdateResult) -> InputMethodHandoff.Request?,
        rollback: @escaping @MainActor (UpdateResult, BackupStore.Backup) async -> Bool
    ) async throws -> Bool {
        let product: ProbeOS.Product = scenario == .weType ? .weType : .doubao
        let running = ![.stopped, .absent, .unreadable, .beforeRotation, .duringRotation,
                        .afterRotation, .latePreference].contains(scenario)
        let observed: ProbeOS.Scenario = switch scenario {
        case .damagedAfterQuit: .damagedAfterQuit
        case .damagedAfterSwap: .damagedAfterSwap
        case .settings: .settings
        case .relaunched: .relaunched
        case .cancellation: .cancellation
        default: .running
        }
        ProbeOS.state.withLock {
            $0 = .init(product: product, scenario: observed, running: running, restore: scenario)
        }
        let fm = FileManager.default
        let root = ProbeOS.root
        let path = URL(fileURLWithPath: ProbeOS.logicalPath)
        let target = try ProbeOS.destination(path)
        let store = root.appendingPathComponent("store")
        let key = BackupStore.key(bundleID: product.bundleID, path: target)
        let data = [ProbeOS.words, ProbeOS.preference, ProbeOS.download,
                    ProbeOS.support.appendingPathComponent("EngineUserDict/Updates")]
        func install(_ resource: String) async throws -> String {
            guard let zip = Bundle.main.url(forResource: resource, withExtension: "zip") else { throw ProbeOS.Failure() }
            let work = root.appendingPathComponent(resource)
            try fm.createDirectory(at: work, withIntermediateDirectories: true)
            let app = try await ArchiveExtractor.extractApp(from: zip, workDir: work)
            try fm.moveItem(at: app, to: target)
            guard let hash = try SignatureVerifier.verifyCodeSignatureCapturingCdhash(appAt: target)
            else { throw ProbeOS.Failure() }
            return hash
        }
        try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        let passed = try await BackupStore.$rootOverride.withValue(store) {
            try await InputMethodDataBackup.$homeOverride.withValue(root) {
                let old = try await install(product.oldZip)
                for item in data {
                    try fm.createDirectory(at: item.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try Data("old".utf8).write(to: item)
                }
                let backup = try await BackupStore.save(appPath: target, key: key, version: "old",
                                                        buildVersion: product.oldBuild, bundleID: product.bundleID)
                let saved = await InputMethodDataBackup.save(bundleName: product.executable, bundleID: product.bundleID, key: key)
                guard saved.count == 2, let support = saved.first(where: { $0.original.path == ProbeOS.support.path }),
                      let pref = saved.first(where: { $0.original.path == ProbeOS.preference.path }) else { return false }
                let snapshot = InputMethodDataBackup.snapshotDirectory(forKey: key)
                let archived = snapshot.appendingPathComponent(support.storedName)
                if scenario == .missing { try fm.removeItem(at: snapshot.appendingPathComponent(pref.storedName)) }
                try fm.removeItem(at: target)
                let current = try await install(product == .doubao ? "DoubaoNew" : "WeType")
                guard current != old else { return false }
                for item in data { try Data("new".utf8).write(to: item) }
                let app = InstalledApp(name: product.executable, bundleID: product.bundleID,
                                       shortVersion: product == .doubao ? "1.2.1" : "3.0.4",
                                       buildVersion: product.newBuild, path: path, isMASApp: false, sparkleFeedURL: nil)
                let result = UpdateResult(app: app, remote: nil, status: .upToDate)
                if scenario == .latePreference {
                    // No captured or live data at preparation time. A preference
                    // appears only when Contents is staged, with no dictionary.
                    try fm.removeItem(at: snapshot)
                    try fm.removeItem(at: ProbeOS.support)
                    try fm.removeItem(at: ProbeOS.preference)
                    do {
                        _ = try await BackupStore.restoreReportingUserData(forKey: key, over: target)
                        return false
                    } catch is InputMethodDataBackup.UnavailableSnapshot {
                        guard try Data(contentsOf: ProbeOS.preference) == Data("late".utf8),
                              !fm.fileExists(atPath: ProbeOS.support.path),
                              try SignatureVerifier.verifyCodeSignatureCapturingCdhash(appAt: target) == current,
                              ProbeOS.state.withLock({ $0.events.isEmpty && $0.whileStaged }) else { return false }
                        return true
                    }
                }
                if [.beforeRotation, .duringRotation, .afterRotation].contains(scenario) {
                    // Seed an interrupted exchange with the real journal and the
                    // two signed builds. Only the launch sweep may settle it.
                    let work = root.appendingPathComponent("Interrupted")
                    try fm.createDirectory(at: work, withIntermediateDirectories: false)
                    let plan = try await InputMethodDataBackup.prepareRestore(
                        from: snapshot, in: work, method: .doubao, bundleID: product.bundleID)
                    let alias = target.appendingPathComponent(InPlaceSwap.rotationStagedName)
                    let contents = target.appendingPathComponent("Contents")
                    try fm.copyItem(at: backup.bundlePath.appendingPathComponent("Contents"), to: alias)
                    let (journal, directory) = try plan.publish(over: target)
                    for entry in journal.entries {
                        guard renamex_np(directory.appendingPathComponent(entry.stored).path, entry.target,
                                         UInt32(RENAME_SWAP)) == 0 else { throw ProbeOS.Failure() }
                        if scenario == .beforeRotation { break }
                    }
                    if scenario == .beforeRotation {
                        try Data("later".utf8).write(to: ProbeOS.preference, options: .atomic)
                    } else if scenario == .duringRotation {
                        // Both siblings survive with no Contents. A damaged
                        // original must keep both copies and the pending data.
                        let original = target.appendingPathComponent(InPlaceSwap.rotationBackupName)
                        try fm.moveItem(at: contents, to: original)
                        let plist = original.appendingPathComponent("Info.plist")
                        let clean = try Data(contentsOf: plist)
                        try (clean + Data([10])).write(to: plist, options: .atomic)
                        guard await InPlaceSwap.recoverInterruptedSwaps(in: target.deletingLastPathComponent()),
                              !fm.fileExists(atPath: contents.path), fm.fileExists(atPath: alias.path),
                              fm.fileExists(atPath: original.path), fm.fileExists(atPath: directory.path),
                              try Data(contentsOf: ProbeOS.words) == Data("old".utf8) else { return false }
                        try clean.write(to: plist, options: .atomic)
                    } else {
                        _ = try fm.replaceItemAt(contents, withItemAt: alias, backupItemName: InPlaceSwap.rotationBackupName)
                    }
                    guard try Data(contentsOf: ProbeOS.words) == Data("old".utf8),
                          InstallCoordinator.processRefusal(for: result, route: .vendor, processes: { [] }) != nil,
                          await InPlaceSwap.recoverInterruptedSwaps(in: target.deletingLastPathComponent()),
                          !fm.fileExists(atPath: directory.path),
                          InstallCoordinator.processRefusal(for: result, route: .vendor, processes: { [] }) == nil,
                          try SignatureVerifier.verifyCodeSignatureCapturingCdhash(appAt: target)
                            == (scenario == .afterRotation ? old : current) else { return false }
                    for item in data {
                        if scenario == .afterRotation && item == ProbeOS.download {
                            guard !fm.fileExists(atPath: item.path) else { return false }
                        } else if scenario == .beforeRotation && item == ProbeOS.preference {
                            guard try Data(contentsOf: item) == Data("later".utf8) else { return false }
                        } else if try Data(contentsOf: item) != Data((scenario == .afterRotation ? "old" : "new").utf8) {
                            return false
                        }
                    }
                    return true
                }
                if scenario == .unreadable { try fm.removeItem(at: target.appendingPathComponent("Contents/Info.plist")) }
                if scenario == .absent { try fm.removeItem(at: target) }
                let unrelated = root.appendingPathComponent("Unrelated")
                if scenario == .redirected {
                    try fm.createDirectory(at: unrelated, withIntermediateDirectories: false)
                    try fm.createSymbolicLink(at: root.appendingPathComponent("Library/Application Support/DuoUpdater"),
                                              withDestinationURL: unrelated)
                } else if scenario == .redirectedBeforeQuit {
                    try fm.createDirectory(at: unrelated, withIntermediateDirectories: false)
                    try fm.createDirectory(at: root.appendingPathComponent("Library/Application Support/DuoUpdater"),
                                           withIntermediateDirectories: false)
                }
                let gui = ![.cli, .unreadable, .absent].contains(scenario)
                let request = gui ? prepare(result) : nil
                if gui, request?.mayQuit != (running && scenario != .permission && scenario != .ambiguous) { return false }
                let success = [.running, .stopped, .weType, .damagedAfterSwap, .unreadable, .absent,
                               .updatedBeforeRescan].contains(scenario)
                let damaged = scenario == .damagedAfterSwap || scenario == .damagedAfterQuit
                let correct = try await Task { @MainActor in
                    if scenario == .running {
                        // Attempt a launch sweep from inside the transaction
                        // after the restored dictionary has gone live.
                        let deferred = Mutex(false)
                        let resultOK = await InPlaceSwap.$preExchangeCheck.withValue({
                            if (try? Data(contentsOf: ProbeOS.words)) == Data("old".utf8) {
                                guard !InPlaceSwap.sweepInterruptedSwaps(in: target.deletingLastPathComponent())
                                else { throw ProbeOS.Failure() }
                                deferred.withLock { $0 = true }
                            }
                        }) { await rollback(result, backup) }
                        return resultOK && deferred.withLock { $0 }
                    }
                    if damaged || [.ambiguous, .weType, .updatedBeforeRescan].contains(scenario) {
                        return await rollback(result, backup)
                    }
                    do {
                        let outcome = try await BackupStore.restoreReportingUserData(
                            forKey: key, over: target, matching: scenario == .cli ? nil : backup, handoff: request)
                        return success && outcome.userData == .restored(2) && outcome.inputMethodBuild == product.oldBuild
                    } catch is CancellationError {
                        return scenario == .cancellation && Task.isCancelled
                    } catch is InputMethodDataBackup.UnavailableSnapshot {
                        if scenario == .redirected { return try fm.contentsOfDirectory(atPath: unrelated.path).isEmpty }
                        if scenario == .redirectedBeforeQuit {
                            let parent = root.appendingPathComponent("Library/Application Support/DuoUpdater/Input Method Restores")
                            return try fm.destinationOfSymbolicLink(atPath: parent.path) == unrelated.path
                                && fm.contentsOfDirectory(atPath: unrelated.path).isEmpty
                        }
                        return scenario == .missing
                    } catch InPlaceSwap.SwapError.invalidTarget(let reason) {
                        return !success && reason.contains("input source")
                    }
                }.value
                let state = ProbeOS.state.withLock { $0 }
                let quit = running && ![.permission, .cli, .missing, .redirected, .ambiguous].contains(scenario)
                let events: [String]
                if scenario == .redirectedBeforeQuit {
                    events = ["verify"]
                } else {
                    events = quit ? ["verify", "quit", "verify"] + (product == .weType || damaged ? [] :
                        ["open-" + (success ? product.oldBuild : product.newBuild)]) : []
                }
                let disk = try? SignatureVerifier.verifyCodeSignatureCapturingCdhash(appAt: target)
                guard correct, state.damaged == damaged,
                      ProbeOS.info(of: target)[product.buildKey] as? String == (success ? product.oldBuild : product.newBuild),
                      state.events == events, request?.needsManualRecovery != true,
                      state.whileStaged == ((success && scenario != .absent) || [.settings, .updater, .relaunched, .lateWriter].contains(scenario)),
                      disk == (damaged ? nil : (success ? old : current)),
                      try Data(contentsOf: archived.appendingPathComponent("Updates/DownloadSessions/package")) == Data("old".utf8),
                      try Data(contentsOf: archived.appendingPathComponent("EngineUserDict/words")) == Data("old".utf8)
                else { return false }
                for item in data {
                    if success && product == .doubao && item == ProbeOS.download {
                        guard !fm.fileExists(atPath: ProbeOS.support.appendingPathComponent("Updates").path) else { return false }
                    } else if try Data(contentsOf: item) != Data((success ? "old" : "new").utf8) { return false }
                }
                return true
            }
        }
        try fm.removeItem(at: root)
        return passed && !fm.fileExists(atPath: root.path)
    }
}

extension BackupStore {
    public static func checkDBXRollback() async throws -> Bool {
        let files = FileManager.default
        let id = "com.dbx.app"
        let root = DuoStateDirectory.base.appending(path: "DBXRollback")
        let target = root.appending(path: "DBX.app")
        let key = BackupStore.key(bundleID: id, path: target)
        let support = URL.applicationSupportDirectory
        guard getenv("DBX_DATA_DIR") == nil, support.resolvingSymlinksInPath().path ==
            DuoStateDirectory.base.deletingLastPathComponent().appending(path: "Library/Application Support")
                .resolvingSymlinksInPath().path else { throw ProbeOS.Failure() }
        let data = support.appending(path: id + "/dbx.db")
        try files.createDirectory(at: data.deletingLastPathComponent(), withIntermediateDirectories: true)
        let marker = Data("preserve".utf8)
        try marker.write(to: data, options: .withoutOverwriting)

        func digest() throws -> String {
            guard let hash = try SignatureVerifier.verifyCodeSignatureCapturingCdhash(appAt: target)
            else { throw ProbeOS.Failure() }
            return hash
        }
        func install(_ resource: String) async throws -> String {
            guard let archive = Bundle.main.url(forResource: resource, withExtension: "zip")
            else { throw ProbeOS.Failure() }
            let work = root.appending(path: resource)
            try files.createDirectory(at: work, withIntermediateDirectories: true)
            let payload = try await ArchiveExtractor.extractApp(from: archive, workDir: work)
            try files.moveItem(at: payload, to: target)
            return try digest()
        }
        return try await BackupStore.$rootOverride.withValue(root.appending(path: "store")) {
            let before = try await install("DBXBackup")
            let saved = try await BackupStore.save(appPath: target, key: key, version: "0.6.84",
                                                   buildVersion: "0.6.84", bundleID: id)
            try files.moveItem(at: target, to: root.appending(path: "Original.app"))
            let current = try await install("DBXCurrent")
            guard before != current,
                  try verifyRestoreIdentity(staged: saved.bundlePath, over: target) == id,
                  try verifyRestoreAuthenticity(staged: saved.bundlePath, over: target) != nil
            else { return false }
            return try await InPlaceSwap.$elevatedShellOverride.withValue({ _ in throw ProbeOS.Failure() }) {
                guard chmod(target.path, 0o555) == 0 else { return false }
                defer { chmod(target.path, 0o755) }
                guard InPlaceSwap.needsElevatedReplace(target: target) else { return false }
                do {
                    // A privileged replacement would invoke this callback just
                    // before authorization. DBX must refuse before that point.
                    try await InPlaceSwap.$preExchangeCheck.withValue({ throw ProbeOS.Failure() }) {
                        _ = try await BackupStore.restore(forKey: key, over: target)
                    }
                    return false
                } catch is OneClickGateRegistry.Withheld {}
                guard try digest() == current, try Data(contentsOf: data) == marker,
                      BackupStore.backup(forKey: key) != nil,
                      chmod(target.path, 0o755) == 0,
                      try await BackupStore.restore(forKey: key, over: target) == "0.6.84",
                      try digest() == before, try Data(contentsOf: data) == marker else { return false }
                return true
            }
        }
    }
}
