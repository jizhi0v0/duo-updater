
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
        case qianwen, qianwenWriter, qianwenSecondCopy, qianwenUnlinkedCopy, qianwenVendorStage, qianwenUserTarget, qianwenOutside
        case absent, unreadable, beforeRotation, duringRotation, afterRotation, latePreference, redirected
        case ambiguous, damagedAfterQuit, damagedAfterSwap, redirectedBeforeQuit, updatedBeforeRescan
        case running, stopped, cli, permission, settings, updater, relaunched, cancellation, missing, lateWriter, weType
    }
}

extension ProbeOS {
    static var support: URL { root.appendingPathComponent("Library/Application Support/" + product.executable) }
    static var words: URL {
        support.appendingPathComponent(product == .qianwen ? "Qime/quick_phrases.json" : "EngineUserDict/words")
    }
    static var preference: URL { root.appendingPathComponent("Library/Preferences/" + product.bundleID + ".plist") }
}

extension InputMethodHandoff.Request {
    public static func checkRestore(
        _ scenario: InputMethodHandoff.RestoreCase,
        prepare: @MainActor (UpdateResult) -> InputMethodHandoff.Request?,
        rollback: @escaping @MainActor (UpdateResult, BackupStore.Backup) async -> Bool
    ) async throws -> Bool {
        let product: ProbeOS.Product = switch scenario {
        case .weType: .weType
        case .qianwen, .qianwenWriter, .qianwenSecondCopy, .qianwenUnlinkedCopy, .qianwenVendorStage, .qianwenUserTarget, .qianwenOutside: .qianwen
        default: .doubao
        }
        let running = ![.qianwen, .qianwenWriter, .qianwenSecondCopy, .qianwenUnlinkedCopy, .qianwenVendorStage, .qianwenUserTarget, .qianwenOutside, .stopped, .absent, .unreadable, .beforeRotation, .duringRotation,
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
        let target: URL = switch scenario {
        case .qianwenUserTarget: root.appendingPathComponent("User/Library/Input Methods/QianwenIME.app")
        case .qianwenOutside: root.appendingPathComponent("Applications/QianwenIME.app")
        default: try ProbeOS.destination(path)
        }
        let store = root.appendingPathComponent("store")
        let key = BackupStore.key(bundleID: product.bundleID, path: target)
        // Seed both the saved and the live profile with distinct bytes, so
        // keeping either set of pending downloads is observable after restore.
        let profile = product == .qianwen
            ? ["Qime/quick_phrases.json", "Qime/qianwen_engine_preferences.conf", "Qime/settings-helper-state.json",
               "Qime/qw.userdb/entry", "Qime/updates/keep"]
            : ["EngineUserDict/words", "EngineUserDict/Updates"]
        let downloads = product == .qianwen
            ? ["updates/pending-install.json", "updates/silent-install-session.json", "updates/installer.dmg"]
            : ["Updates/DownloadSessions/package"]
        let pending = downloads.map { ProbeOS.support.appendingPathComponent($0) }
        let data = [ProbeOS.preference] + profile.map { ProbeOS.support.appendingPathComponent($0) } + pending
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
                let current = try await install(product.newZip)
                guard current != old else { return false }
                if scenario == .qianwenSecondCopy {
                    try fm.createDirectory(at: ProbeOS.otherCopy.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try fm.copyItem(at: target, to: ProbeOS.otherCopy)
                }
                for item in data { try Data("new".utf8).write(to: item) }
                let app = InstalledApp(name: product.executable, bundleID: product.bundleID,
                                       shortVersion: product.marketing,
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
                        if scenario == .afterRotation && pending.contains(item) {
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
                let gui = ![.cli, .qianwenUnlinkedCopy, .unreadable, .absent, .qianwenUserTarget, .qianwenOutside].contains(scenario)
                let request = gui ? prepare(result) : nil
                if gui, request?.mayQuit != (running && scenario != .permission && scenario != .ambiguous) { return false }
                let success = [.running, .stopped, .weType, .qianwen, .damagedAfterSwap, .unreadable, .absent,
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
                    } catch InPlaceSwap.SwapError.notReplaceable(let reason) {
                        return scenario == .qianwenVendorStage && reason.contains("Contents_update")
                    } catch InPlaceSwap.SwapError.invalidTarget(let reason) {
                        if [.qianwenUserTarget, .qianwenOutside].contains(scenario) {
                            return reason.contains("system installation path")
                        }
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
                if scenario == .qianwenVendorStage {
                    guard try Data(contentsOf: ProbeOS.vendorStage.appendingPathComponent("payload")) == Data("vendor".utf8)
                    else { return false }
                    try fm.removeItem(at: ProbeOS.vendorStage)
                }
                let disk = try? SignatureVerifier.verifyCodeSignatureCapturingCdhash(appAt: target)
                guard correct, state.damaged == damaged,
                      ProbeOS.info(of: target)[product.buildKey] as? String == (success ? product.oldBuild : product.newBuild),
                      state.events == events, request?.needsManualRecovery != true,
                      state.whileStaged == ((success && scenario != .absent) || [.settings, .updater, .relaunched, .lateWriter, .qianwenWriter, .qianwenSecondCopy, .qianwenUnlinkedCopy, .qianwenVendorStage].contains(scenario)),
                      disk == (damaged ? nil : (success ? old : current))
                else { return false }
                for path in profile + downloads {
                    guard try Data(contentsOf: archived.appendingPathComponent(path)) == Data("old".utf8) else { return false }
                }
                for item in data {
                    if success && product != .weType && pending.contains(item) {
                        let directory = product == .qianwen ? "updates" : "Updates"
                        guard !fm.fileExists(atPath: ProbeOS.support.appendingPathComponent(directory).path) else { return false }
                    } else if try Data(contentsOf: item) != Data((success ? "old" : "new").utf8) { return false }
                }
                return true
            }
        }
        try fm.removeItem(at: root)
        return passed && !fm.fileExists(atPath: root.path)
    }
}
