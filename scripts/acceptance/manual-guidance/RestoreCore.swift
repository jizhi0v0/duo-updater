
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
        case qianwen, qianwenRepair, qianwenSigner, qianwenAbsent, qianwenWriter, qianwenSecondCopy, qianwenUnlinkedCopy, qianwenVendorStage, qianwenUserTarget, qianwenOutside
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
    // A preference admitted by the old name rule is valid for recovery of
    // an existing journal, but must not authorize a new exchange.
    private static func rejectsNewLegacyRestore(snapshot: URL, legacy: URL, live: [URL]) async throws -> Bool {
        let fm = FileManager.default
        let scratch = ProbeOS.root.appendingPathComponent("LegacyRestore")
        try fm.createDirectory(at: scratch, withIntermediateDirectories: false)
        let copy = scratch.appendingPathComponent("UserData")
        try fm.copyItem(at: snapshot, to: copy)
        let file = copy.appendingPathComponent("userdata.json")
        guard var manifest = try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any],
              var entries = manifest["entries"] as? [[String: String]] else { return false }
        let stored = "Preferences-" + legacy.lastPathComponent
        try Data("old".utf8).write(to: copy.appendingPathComponent(stored))
        entries.append(["originalPath": legacy.path, "storedName": stored])
        manifest["entries"] = entries
        try JSONSerialization.data(withJSONObject: manifest).write(to: file)
        do {
            _ = try await InputMethodDataBackup.prepareRestore(
                from: copy, in: scratch, method: .doubao, bundleID: ProbeOS.product.bundleID)
            return false
        } catch is InputMethodDataBackup.UnavailableSnapshot {
            return try (live + [legacy]).allSatisfy { try Data(contentsOf: $0) == Data("new".utf8) }
        }
    }

    private static func rejectsIncompleteRestore(snapshot: URL, archived: URL, key: String,
                                                  target: URL, current: String, live: [URL]) async throws -> Bool {
        let words = archived.appendingPathComponent("Qime/quick_phrases.json")
        for item in [words, words.deletingLastPathComponent()] {
            guard geteuid() != 0, chmod(item.path, 0) == 0 else { throw ProbeOS.Failure() }
            defer { _ = chmod(item.path, 0o700) }
            do {
                _ = try await BackupStore.restoreReportingUserData(forKey: key, over: target)
                return false
            } catch BackupStore.BackupError.copyFailed(let path) {
                guard path == snapshot.path else { return false }
            }
            let scratch = ProbeOS.root.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: false)
            do {
                _ = try await InputMethodDataBackup.prepareRestore(
                    from: snapshot, in: scratch, method: .qianwen, bundleID: ProbeOS.product.bundleID)
                return false
            } catch is InputMethodDataBackup.UnavailableSnapshot {}
            guard try SignatureVerifier.verifyCodeSignatureCapturingCdhash(appAt: target) == current,
                  try live.allSatisfy({ try Data(contentsOf: $0) == Data("new".utf8) }),
                  ProbeOS.state.withLock({ !$0.whileStaged && $0.events.isEmpty }) else { return false }
        }
        return try Data(contentsOf: words) == Data("old".utf8)
    }

    // A repair can replace only the executable. Put the genuine signed
    // fixture back at each exchange boundary without changing the plist or
    // Contents identity. No fixture executable is launched.
    private static func rejectsArrivingSigner(key: String, target: URL, current: String,
                                               live: [URL], archived: URL) async throws -> Bool {
        let fm = FileManager.default
        let contents = target.appendingPathComponent("Contents")
        let plist = contents.appendingPathComponent("Info.plist")
        let executable = contents.appendingPathComponent("MacOS/QianwenIME")
        let parked = ProbeOS.root.appendingPathComponent("ParkedExecutable")
        let staged = target.appendingPathComponent(InPlaceSwap.rotationStagedName)
        let bytes = try Data(contentsOf: plist)
        guard let identity = try InputMethodDataBackup.PreparedRestore.Identity.read(contents),
              let team = try SignatureVerifier.teamIdentifier(at: target), team != ProbeOS.product.team
        else { return false }
        for afterData in [false, true] {
            try fm.moveItem(at: executable, to: parked)
            guard (try? SignatureVerifier.teamIdentifier(at: target)) == nil else { return false }
            let inserted = Mutex(false)
            do {
                _ = try await InPlaceSwap.$preExchangeCheck.withValue({
                    let fm = FileManager.default
                    guard fm.fileExists(atPath: staged.path) else { return }
                    let words = try Data(contentsOf: ProbeOS.words)
                    if afterData && words == Data("new".utf8) { return }
                    let expected = Data((afterData ? "old" : "new").utf8)
                    guard words == expected, try Data(contentsOf: ProbeOS.preference) == expected
                    else { throw ProbeOS.Failure() }
                    try fm.moveItem(at: parked, to: executable)
                    guard try SignatureVerifier.teamIdentifier(at: target) == team else { throw ProbeOS.Failure() }
                    inserted.withLock { $0 = true }
                }) {
                    try await BackupStore.restoreReportingUserData(forKey: key, over: target)
                }
                return false
            } catch InPlaceSwap.SwapError.invalidTarget(let reason) {
                guard reason.contains("installed input method"), inserted.withLock({ $0 }),
                      try InputMethodDataBackup.PreparedRestore.Identity.read(contents) == identity,
                      try Data(contentsOf: plist) == bytes, !fm.fileExists(atPath: staged.path),
                      try SignatureVerifier.verifyCodeSignatureCapturingCdhash(appAt: target) == current,
                      try live.allSatisfy({ try Data(contentsOf: $0) == Data("new".utf8) }),
                      try Data(contentsOf: archived.appendingPathComponent("Qime/quick_phrases.json")) == Data("old".utf8),
                      ProbeOS.state.withLock({ $0.whileStaged && $0.events.isEmpty }) else { return false }
            }
        }
        return true
    }

    public static func checkRestore(
        _ scenario: InputMethodHandoff.RestoreCase,
        prepare: @MainActor (UpdateResult) -> InputMethodHandoff.Request?,
        rollback: @escaping @MainActor (UpdateResult, BackupStore.Backup) async -> Bool
    ) async throws -> Bool {
        let product: ProbeOS.Product = switch scenario {
        case .weType: .weType
        case .qianwen, .qianwenRepair, .qianwenSigner, .qianwenAbsent, .qianwenWriter, .qianwenSecondCopy, .qianwenUnlinkedCopy, .qianwenVendorStage, .qianwenUserTarget, .qianwenOutside: .qianwen
        default: .doubao
        }
        let running = product != .qianwen && ![.stopped, .absent, .unreadable, .beforeRotation, .duringRotation,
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
                if scenario == .qianwenSigner {
                    return try await rejectsArrivingSigner(key: key, target: target, current: current,
                                                           live: data, archived: archived)
                }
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
                    let legacy = ProbeOS.preference.deletingLastPathComponent()
                        .appendingPathComponent("org.example.DoubaoImeSogou.plist")
                    try Data("new".utf8).write(to: legacy)
                    if scenario == .beforeRotation {
                        guard try await rejectsNewLegacyRestore(snapshot: snapshot, legacy: legacy, live: data)
                        else { return false }
                    }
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
                    // Earlier builds included this name-only match. Extend the
                    // published journal without relaxing today's capture rules.
                    typealias Plan = InputMethodDataBackup.PreparedRestore
                    let parked = directory.appendingPathComponent("Preferences-" + legacy.lastPathComponent)
                    try Data("old".utf8).write(to: parked)
                    guard let saved = try Plan.Identity.read(parked) else { return false }
                    let extra = Plan.Journal.Entry(target: legacy.path, stored: parked.lastPathComponent,
                                                   original: try Plan.Identity.read(legacy), replacement: saved)
                    let published = Plan.Journal(appPath: journal.appPath, bundleID: journal.bundleID,
                                                 before: journal.before, after: journal.after, entries: journal.entries + [extra])
                    try JSONEncoder().encode(published).write(to: directory.appendingPathComponent("restore.json"), options: .atomic)
                    for entry in published.entries {
                        guard renamex_np(directory.appendingPathComponent(entry.stored).path, entry.target,
                                         UInt32(RENAME_SWAP)) == 0 else { throw ProbeOS.Failure() }
                        if scenario == .beforeRotation { break }
                    }
                    if scenario == .beforeRotation {
                        try Data("later".utf8).write(to: ProbeOS.preference, options: .atomic)
                        try Data("later".utf8).write(to: legacy, options: .atomic)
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
                    let expected = scenario == .beforeRotation ? "later" : (scenario == .afterRotation ? "old" : "new")
                    guard try Data(contentsOf: legacy) == Data(expected.utf8) else { return false }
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
                if scenario == .qianwenRepair {
                    guard try await rejectsIncompleteRestore(snapshot: snapshot, archived: archived, key: key,
                                                             target: target, current: current, live: data)
                    else { return false }
                    // With no signature or executable, readable metadata still
                    // identifies an incompatible copy. Then retry with no plist.
                    let contents = target.appendingPathComponent("Contents")
                    let plist = contents.appendingPathComponent("Info.plist")
                    let info = SignatureVerifier.infoPlist(of: target)
                    try fm.removeItem(at: contents)
                    try fm.createDirectory(at: contents, withIntermediateDirectories: false)
                    for (keyName, value) in ["QianwenUpdateChannel": "beta", "QianwenSubVersion": "debug",
                                             "CFBundleExecutable": "QianwenIMEUpdater", "CFBundleVersion": "1.3..76",
                                             "CFBundleShortVersionString": "1.3.9"] {
                        var changed = info
                        changed[keyName] = value
                        let bytes = try PropertyListSerialization.data(fromPropertyList: changed, format: .xml, options: 0)
                        try bytes.write(to: plist)
                        guard (try? SignatureVerifier.teamIdentifier(at: target)) == nil else { return false }
                        do {
                            _ = try await BackupStore.restoreReportingUserData(forKey: key, over: target)
                            return false
                        } catch InPlaceSwap.SwapError.invalidTarget(let reason) {
                            guard reason.contains("installed input method"), try Data(contentsOf: plist) == bytes,
                                  try data.allSatisfy({ try Data(contentsOf: $0) == Data("new".utf8) }),
                                  ProbeOS.state.withLock({ !$0.whileStaged && $0.events.isEmpty }) else { return false }
                        }
                    }
                    try fm.removeItem(at: plist)
                }
                if scenario == .unreadable { try fm.removeItem(at: target.appendingPathComponent("Contents/Info.plist")) }
                let absent = scenario == .absent || scenario == .qianwenAbsent
                if absent { try fm.removeItem(at: target) }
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
                let gui = ![.cli, .qianwenRepair, .qianwenAbsent, .qianwenUnlinkedCopy, .unreadable, .absent, .qianwenUserTarget, .qianwenOutside].contains(scenario)
                let request = gui ? prepare(result) : nil
                if gui, request?.mayQuit != (running && scenario != .permission && scenario != .ambiguous) { return false }
                let success = [.running, .stopped, .weType, .qianwen, .qianwenRepair, .qianwenAbsent, .damagedAfterSwap, .unreadable, .absent,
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
                            forKey: key, over: target, matching: [.cli, .qianwenRepair, .qianwenAbsent].contains(scenario) ? nil : backup, handoff: request)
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
                      state.whileStaged == ((success && !absent) || [.settings, .updater, .relaunched, .lateWriter, .qianwenWriter, .qianwenSecondCopy, .qianwenUnlinkedCopy, .qianwenVendorStage].contains(scenario)),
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

extension InputMethodHandoff {
    // Unlike the GUI and CLI outcome fixtures, take each backup through
    // production discovery, ditto, hidden staging and pending publication.
    public static func checkQianwenBackup() async throws -> Bool {
        let fm = FileManager.default
        let product = ProbeOS.Product.qianwen
        let prior = ProbeOS.product
        ProbeOS.state.withLock { $0.product = product }
        defer { ProbeOS.state.withLock { $0.product = prior } }
        guard geteuid() != 0, let zip = Bundle.main.url(forResource: product.oldZip, withExtension: "zip")
        else { throw ProbeOS.Failure() }
        let home = DuoStateDirectory.base.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: home, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: home) }
        let target = home.appendingPathComponent("Library/Input Methods/QianwenIME.app")
        let source = try await ArchiveExtractor.extractApp(from: zip, workDir: home)
        try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fm.moveItem(at: source, to: target)
        guard try SignatureVerifier.verifyCodeSignatureCapturingCdhash(appAt: target) != nil else { return false }
        let app = InstalledApp(name: product.executable, bundleID: product.bundleID, shortVersion: "1.2.26",
                               buildVersion: product.oldBuild, path: target, isMASApp: false, sparkleFeedURL: nil)
        return try await BackupStore.$rootOverride.withValue(home.appendingPathComponent("store")) {
            try await BackupStore.$destinationOverride.withValue(.local) {
                try await InstallJournal.$rootOverride.withValue(home.appendingPathComponent("journal")) {
                    try await InputMethodDataBackup.$homeOverride.withValue(home) {
                        try await checkGenerations(app, home: home, id: product.bundleID)
                    }
                }
            }
        }
    }

    private static func checkGenerations(_ app: InstalledApp, home: URL, id: String) async throws -> Bool {
        let fm = FileManager.default
        let key = BackupStore.key(bundleID: id, path: app.path)
        let lock = ProcessInstallLock(url: home.appendingPathComponent("install.lock"))
        let pending = BackupStore.pendingBackupsRoot.appendingPathComponent(key)
        let previous = BackupStore.root.appendingPathComponent(key)
        let support = home.appendingPathComponent("Library/Application Support/QianwenIME")
        let words = support.appendingPathComponent("Qime/quick_phrases.json")
        let prefs = home.appendingPathComponent("Library/Preferences")
        let pref = prefs.appendingPathComponent(id + ".plist")
        let storedWords = "UserData/Application_Support-QianwenIME/Qime/quick_phrases.json"
        let storedPref = "UserData/Preferences-" + pref.lastPathComponent
        func write(_ value: String) throws {
            for file in [words, pref] {
                try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                try Data(value.utf8).write(to: file)
            }
        }
        func capture(_ dir: URL) throws -> [Data] {
            let copy = dir.appendingPathComponent(app.path.lastPathComponent)
            guard let hash = try SignatureVerifier.verifyCodeSignatureCapturingCdhash(appAt: copy)
            else { throw ProbeOS.Failure() }
            return try [Data(hash.utf8)] + ["backup.json", "UserData/userdata.json", storedWords, storedPref].map {
                try Data(contentsOf: dir.appendingPathComponent($0))
            }
        }
        func take(_ expected: InstallCoordinator.BackupOutcome, _ settlement: BackupStore.PendingSettlement) async -> Bool {
            let outcome = await InstallCoordinator.backUp(app, route: .vendor)
            let settled = await InstallCoordinator.settlePendingBackup(for: app, lock: lock)
            return outcome == expected && settled == settlement
                && backupPermitsInstall(outcome, for: app) == (expected == .saved)
        }
        func interruptedRetry(_ expected: BackupStore.PendingSettlement) async throws -> Bool {
            let target = VersionSide(marketing: "1.3.10", build: "1.3.10.76")
            guard let earlier = await InstallJournal.begin(app: app, route: .vendor, target: target),
                  earlier.file.deletingLastPathComponent().path == home.appendingPathComponent("journal").path
            else { return false }
            defer { try? fm.removeItem(at: earlier.file) }
            // Simulate the writer disappearing before it took a backup.
            earlier.update { $0.owner = .init(pid: getpid(), started: 0) }
            let original = try Data(contentsOf: earlier.file)
            guard let retry = await InstallJournal.begin(app: app, route: .vendor, target: target) else { return false }
            let outcome = await InstallCoordinator.backUp(app, route: .vendor)
            let settled = await InstallCoordinator.settlePendingBackup(for: app, lock: lock)
            await retry.finish(succeeded: false)
            return try outcome == .skippedForEarlierInstall(.interrupted) && !backupPermitsInstall(outcome, for: app)
                && settled == expected && InstallJournal.standing(of: app.path) == .interrupted
                && Data(contentsOf: earlier.file) == original && !fm.fileExists(atPath: retry.file.path)
        }
        func reject(_ path: URL, mode: mode_t, empty: Bool = false) async throws -> Bool {
            guard chmod(path.path, mode) == 0 else { throw ProbeOS.Failure() }
            defer { _ = chmod(path.path, 0o700) }
            if path == prefs {
                guard try Data(contentsOf: pref) == Data("next".utf8),
                      (try? fm.contentsOfDirectory(atPath: prefs.path)) == nil else { return false }
            }
            return await take(.failed, empty ? .none : .kept)
        }

        try write("next")
        guard try await interruptedRetry(.none), !fm.fileExists(atPath: previous.path),
              !fm.fileExists(atPath: pending.path) else { return false }
        guard try await reject(prefs, mode: 0o100, empty: true), !fm.fileExists(atPath: pending.path) else { return false }
        try write("original")
        guard await take(.saved, .kept), await BackupStore.promotePending(forKey: key) else { return false }
        try write("pending")
        guard await take(.saved, .kept) else { return false }
        let saved = try capture(previous)
        let waiting = try capture(pending)
        guard saved.suffix(2).allSatisfy({ $0 == Data("original".utf8) }),
              waiting.suffix(2).allSatisfy({ $0 == Data("pending".utf8) }) else { return false }

        try write("next")
        guard try await interruptedRetry(.kept), try capture(previous) == saved,
              try capture(pending) == waiting else { return false }
        let denied: [(URL, mode_t)] = [(prefs, 0o100), (support.deletingLastPathComponent(), 0),
                                        (words.deletingLastPathComponent(), 0), (words, 0)]
        for (path, mode) in denied {
            guard try await reject(path, mode: mode),
                  try capture(previous) == saved, try capture(pending) == waiting else { return false }
        }
        func preserved() async throws -> Bool {
            guard await take(.failed, .kept), try capture(previous) == saved,
                  try capture(pending) == waiting else { return false }
            return true
        }
        // The designated requirement and scanner facts still match. Only
        // resource verification distinguishes this copy from the healthy one.
        let resource = app.path.appendingPathComponent("Contents/Resources/BackupCheck.txt")
        let original = try Data(contentsOf: resource)
        try Data("damaged".utf8).write(to: resource, options: .atomic)
        guard try Data(contentsOf: resource) == Data("damaged".utf8),
              try BackupStore.verifyRestoreAuthenticity(staged: app.path, over: app.path) != nil,
              matchesInstalledCopy(app, info: ProbeOS.info(of: app.path), team: try ProbeOS.team(at: app.path)),
              (try? SignatureVerifier.verifyCodeSignatureCapturingCdhash(appAt: app.path)) == nil,
              try await preserved(), try Data(contentsOf: words) == Data("next".utf8),
              try Data(contentsOf: pref) == Data("next".utf8) else { return false }
        try original.write(to: resource, options: .atomic)
        guard try SignatureVerifier.verifyCodeSignatureCapturingCdhash(appAt: app.path) != nil else { return false }
        let parked = home.appendingPathComponent("Parked")
        let containers = home.appendingPathComponent("Library/Containers")
        try fm.createDirectory(at: containers.appendingPathComponent(id), withIntermediateDirectories: true)
        for source in [prefs, support.deletingLastPathComponent(), containers, support, pref] {
            try fm.moveItem(at: source, to: parked)
            try fm.createSymbolicLink(at: source, withDestinationURL: parked)
            guard try await preserved() else { return false }
            try fm.removeItem(at: source)
            try fm.moveItem(at: parked, to: source)
        }
        try fm.removeItem(at: containers)
        try fm.moveItem(at: support, to: parked)
        try Data("file".utf8).write(to: support)
        guard try await preserved() else { return false }
        try fm.removeItem(at: support)
        try fm.moveItem(at: parked, to: support)
        let extra = prefs.appendingPathComponent(id + ".qa one.plist")
        try Data("one".utf8).write(to: extra)
        for stem in ["qa+one", "QA+one"] {
            let alias = prefs.appendingPathComponent(id + "." + stem + ".plist")
            try Data("two".utf8).write(to: alias)
            guard try await preserved() else { return false }
            try fm.removeItem(at: alias)
        }
        try fm.removeItem(at: extra)
        try fm.removeItem(at: pref)
        try fm.createDirectory(at: pref, withIntermediateDirectories: false)
        guard try await preserved() else { return false }
        try fm.removeItem(at: pref)
        try fm.createSymbolicLink(at: pref, withDestinationURL: home.appendingPathComponent("missing"))
        guard try fm.contentsOfDirectory(atPath: prefs.path).contains(pref.lastPathComponent),
              try await preserved() else { return false }
        try fm.removeItem(at: pref)
        try write("next")
        guard await take(.saved, .kept), try capture(previous) == saved,
              try capture(pending).suffix(2).allSatisfy({ $0 == Data("next".utf8) }) else { return false }
        let plan = try await InputMethodDataBackup.prepareRestore(
            from: pending.appendingPathComponent("UserData"), in: home, method: .qianwen, bundleID: id)
        guard Set(plan.items.map { $0.target.path }) == [support.path, pref.path] else { return false }
        try fm.removeItem(at: prefs)
        guard await take(.saved, .kept), !fm.fileExists(atPath: pending.appendingPathComponent(storedPref).path),
              try Data(contentsOf: pending.appendingPathComponent(storedWords)) == Data("next".utf8)
        else { return false }

        // With no recorded snapshot, a late preference alone must still
        // prevent a bundle-only downgrade, even when listing is denied.
        try fm.removeItem(at: support)
        func prepare() async throws -> InputMethodDataBackup.PreparedRestore {
            try await InputMethodDataBackup.prepareRestore(from: nil, in: home, method: .qianwen, bundleID: id)
        }
        let empty = try await prepare()
        guard try empty.exchange(over: app.path, check: {}, finish: { true }) else { return false }
        try fm.createDirectory(at: prefs, withIntermediateDirectories: false)
        try Data("late".utf8).write(to: pref)
        guard chmod(prefs.path, 0o100) == 0 else { throw ProbeOS.Failure() }
        defer { _ = chmod(prefs.path, 0o700) }
        do { _ = try await prepare(); return false } catch is InputMethodDataBackup.UnavailableSnapshot {}
        do { try empty.exchange(over: app.path, check: {}, finish: {}); return false }
        catch is InputMethodDataBackup.UnavailableSnapshot {}
        return try Data(contentsOf: pref) == Data("late".utf8)
    }
}
