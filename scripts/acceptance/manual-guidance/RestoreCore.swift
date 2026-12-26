
extension InputMethodHandoff {
    public static func restoreInstances(_ app: InstalledApp) -> [pid_t] { ProbeOS.instances(of: app) }

    public enum RestoreCase: Sendable {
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
        prepare: @MainActor (UpdateResult) -> InputMethodHandoff.Request?
    ) async throws -> Bool {
        let product: ProbeOS.Product = scenario == .weType ? .weType : .doubao
        let running = scenario != .stopped
        let observed: ProbeOS.Scenario = switch scenario {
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
        let data = [ProbeOS.words, ProbeOS.preference, ProbeOS.download]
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
                let request = scenario == .cli ? nil : prepare(result)
                if scenario != .cli, request?.mayQuit != (running && scenario != .permission) { return false }
                let success = [.running, .stopped, .weType].contains(scenario)
                let correct = try await Task { @MainActor in
                    do {
                        let outcome = try await BackupStore.restoreReportingUserData(
                            forKey: key, over: target, matching: backup, handoff: request)
                        return success && outcome.userData == .restored(2)
                    } catch is CancellationError {
                        return scenario == .cancellation && Task.isCancelled
                    } catch is InputMethodDataBackup.UnavailableSnapshot {
                        return scenario == .missing
                    } catch InPlaceSwap.SwapError.invalidTarget(let reason) {
                        return !success && reason.contains("input source")
                    }
                }.value
                let state = ProbeOS.state.withLock { $0 }
                let quit = running && ![.permission, .cli, .missing].contains(scenario)
                let events = quit ? ["verify", "quit", "verify"] + (product == .weType ? [] :
                    ["open-" + (success ? product.oldBuild : product.newBuild)]) : []
                guard correct, state.events == events, request?.needsManualRecovery != true,
                      state.whileStaged == (success || [.settings, .updater, .relaunched, .lateWriter].contains(scenario)),
                      try SignatureVerifier.verifyCodeSignatureCapturingCdhash(appAt: target) == (success ? old : current),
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
