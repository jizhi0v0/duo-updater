
// Compiled only into the private Core export. Build historical records by
// hand because production must no longer create Sogou backups.
public struct SogouProbe {
    public enum Scenario: Sendable { case retained(UpdateResult), sharedData, history }

    private let home: URL
    private let id = "com.sogou.inputmethod.sogou"
    private let other = "org.example.Other"
    private let fm = FileManager.default
    private var target: URL { home.appendingPathComponent("Library/Input Methods/Renamed.app") }

    public static func check(_ scenario: Scenario) async throws -> Bool {
        let home = DuoStateDirectory.base.appendingPathComponent(UUID().uuidString)
        let probe = Self(home: home)
        try probe.fm.createDirectory(at: home, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? probe.fm.removeItem(at: home) }
        // A temporary parent can pass down a group the runner cannot
        // restore with aa -no-ignore-eperm. Seed only our new fixture root.
        try probe.fm.setAttributes([.groupOwnerAccountID: NSNumber(value: getgid())], ofItemAtPath: home.path)
        return try await BackupStore.$rootOverride.withValue(home.appendingPathComponent("backups")) {
            try await BackupStore.$destinationOverride.withValue(.local) {
                try await InstallJournal.$rootOverride.withValue(home.appendingPathComponent("journal")) {
                    try await InputMethodDataBackup.$homeOverride.withValue(home) {
                        switch scenario {
                        case .retained(let cached): try await probe.retained(cached)
                        case .sharedData: try await probe.sharedData()
                        case .history: try await probe.history()
                        }
                    }
                }
            }
        }
    }

    private func put(_ bytes: Data, at url: URL) throws {
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try bytes.write(to: url)
    }

    private func package(_ owner: String, current: Bool = false) throws -> Data {
        try PropertyListSerialization.data(fromPropertyList: [
            "CFBundleIdentifier": owner, "CFBundleShortVersionString": current ? "6.25.5.12049" : "6.25.4.12030",
            "CFBundleVersion": current ? "12049" : "12030"
        ], format: .xml, options: 0)
    }

    private func retained(_ cached: UpdateResult) async throws -> Bool {
        guard cached.remote?.vendorInstallerKind == .zip, cached.hasUpdate,
              OneClickGateRegistry.mutablePathRefusal(for: cached.app, offering: cached.remote) != nil,
              let gate = OneClickGateRegistry.withholding(cached.app, offering: cached.remote) else { return false }
        let encoded = try JSONEncoder().encode(gate.requirement)
        guard case .manualOnly = try JSONDecoder().decode(OneClickGate.Requirement.self, from: encoded) else { return false }
        let coordinator = InstallCoordinator(permits: InstallPermits(downloads: 1, applies: 1))
        do {
            _ = try await coordinator.perform(cached, route: .vendor, installedPopulation: [cached.app],
                                               digestOnlyAllowed: false, progress: { _ in })
            return false
        } catch is OneClickGateRegistry.Withheld {}

        // The stale row names a different product. Neither the new payload
        // nor the live target may be identified solely from the row.
        let app = InstalledApp(name: "Renamed", bundleID: other, shortVersion: "6.25.4.12030",
                               buildVersion: "12030", path: target, isMASApp: false, sparkleFeedURL: nil)
        let stale = UpdateResult(app: app, remote: cached.remote, status: cached.status)
        let staged = home.appendingPathComponent("Download.app")
        let plist = "Contents/Info.plist"
        for (liveID, payloadID) in [(id, other), (other, id)] {
            let live = try package(liveID), payload = try package(payloadID, current: true)
            try put(live, at: target.appendingPathComponent(plist))
            try put(payload, at: staged.appendingPathComponent(plist))
            do {
                try await VendorInstaller().installApp(staged, over: stale, stagedCheck: nil, refuseElevation: true)
                return false
            } catch is OneClickGateRegistry.Withheld {}
            guard try Data(contentsOf: target.appendingPathComponent(plist)) == live,
                  try Data(contentsOf: staged.appendingPathComponent(plist)) == payload else { return false }
        }
        return true
    }

    private func sharedData() async throws -> Bool {
        let key = BackupStore.key(bundleID: id, path: target)
        let dir = InputMethodDataBackup.snapshotDirectory(forKey: key)
        let prefs = home.appendingPathComponent("Library/Preferences/org.example.Control.plist")
        let matched = home.appendingPathComponent("Library/Preferences/org.example.SogouControl.plist")
        let support = home.appendingPathComponent("Library/Application Support/Sogou")
        let sibling = support.appendingPathComponent("duo-control/CONTROL")
        let old = Data("A".utf8), live = Data("B".utf8)
        for url in [prefs, matched, sibling] { try put(live, at: url) }
        let stored = "Preferences-" + prefs.lastPathComponent
        let shared = "Application_Support-Sogou"
        try put(old, at: dir.appendingPathComponent(stored))
        try put(old, at: dir.appendingPathComponent(shared + "/duo-control/CONTROL"))
        let manifest = dir.appendingPathComponent("userdata.json")
        let first = ["originalPath": prefs.path, "storedName": stored]
        let matchedName = "Preferences-" + matched.lastPathComponent
        try put(old, at: dir.appendingPathComponent(matchedName))
        guard InputMethodDataBackup.locations(bundleName: "SogouInput", bundleID: id).isEmpty,
              InputMethodDataBackup.locations(bundleName: "Sogou", bundleID: nil).isEmpty else { return false }
        for second in [["originalPath": support.path, "storedName": shared],
                       ["originalPath": matched.path, "storedName": matchedName]] {
            let bytes = try JSONSerialization.data(withJSONObject: ["savedAt": 0, "entries": [first, second]])
            try put(bytes, at: manifest)
            do {
                _ = try await InputMethodDataBackup.restore(forKey: key, from: dir)
                return false
            } catch is com_sogou_inputmethod_sogou.UnsafeRestore {}
            guard try Data(contentsOf: manifest) == bytes, try Data(contentsOf: prefs) == live,
                  try Data(contentsOf: matched) == live, try Data(contentsOf: sibling) == live else { return false }
        }
        // The first entry alone is a valid restore. Refuse by owner even
        // without a shared directory, then prove the neutral control can move.
        try put(try JSONSerialization.data(withJSONObject: ["savedAt": 0, "entries": [first]]), at: manifest)
        do {
            _ = try await InputMethodDataBackup.restoreReporting(forKey: key, from: dir, bundleName: "Renamed", bundleID: id)
            return false
        } catch is com_sogou_inputmethod_sogou.UnsafeRestore {}
        guard try Data(contentsOf: prefs) == live else { return false }
        let restored = try await InputMethodDataBackup.restore(forKey: key, from: dir)
        return try restored.count == 1 && Data(contentsOf: prefs) == old && Data(contentsOf: sibling) == live
    }

    private func history() async throws -> Bool {
        // Keep the selected key even if the target later disappears.
        let key = BackupStore.key(bundleID: id, path: target)
        let generation = BackupStore.root.appendingPathComponent(key)
        let plist = "Contents/Info.plist"
        let source = target.lastPathComponent + "/" + plist
        let live = target.appendingPathComponent(plist)
        let original = try package(id), current = try package(id, current: true)
        let foreign = try package(other)
        func seed(_ dir: URL, _ bundle: Data, recorded: Bool = false, rollback: Bool = false) throws -> Data {
            var fields: [String: Any] = ["originalPath": target.path, "bundleName": target.lastPathComponent,
                "version": "6.25.4.12030", "savedAt": 0, "purpose": rollback ? "installRollbackPoint" : "userBackup"]
            if recorded { fields["bundleID"] = id }
            let meta = try JSONSerialization.data(withJSONObject: fields)
            try put(meta, at: dir.appendingPathComponent("backup.json"))
            try put(bundle, at: dir.appendingPathComponent(source))
            return meta
        }
        func refused(_ purpose: BackupStore.Purpose = .userBackup) async throws -> Bool {
            do {
                _ = try await BackupStore.restoreReportingUserData(forKey: key, over: target, from: purpose)
                return false
            } catch is com_sogou_inputmethod_sogou.UnsafeRestore { return true }
        }

        // Isolate each identity signal: live target, recorded ID, then
        // the actual backed-up bundle with a missing or repurposed target.
        for (installed, archived, recorded) in [(current, foreign, false), (foreign, foreign, true), (foreign, original, false)] {
            try put(installed, at: live)
            let meta = try seed(generation, archived, recorded: recorded)
            guard try await refused(), try Data(contentsOf: live) == installed,
                  try Data(contentsOf: generation.appendingPathComponent(source)) == archived,
                  try Data(contentsOf: generation.appendingPathComponent("backup.json")) == meta else { return false }
        }
        let rollback = BackupStore.rollbackPointsRoot.appendingPathComponent(key)
        _ = try seed(rollback, original, rollback: true)
        try fm.removeItem(at: target)
        guard try await refused(.installRollbackPoint), !fm.fileExists(atPath: target.path),
              try Data(contentsOf: rollback.appendingPathComponent(source)) == original else { return false }

        try put(current, at: live)
        let pending = BackupStore.pendingBackupsRoot.appendingPathComponent(key)
        do {
            _ = try await BackupStore.savePending(appPath: target, key: key, version: "6.25.5.12049", bundleID: other)
            return false
        } catch BackupStore.BackupError.copyFailed {}
        guard !fm.fileExists(atPath: pending.path) else { return false }
        let pendingMeta = try seed(pending, original)
        let marker = generation.appendingPathComponent("CONTROL")
        try put(Data("kept".utf8), at: marker)
        guard await BackupStore.settlePending(forKey: key) == .promotionFailed,
              try Data(contentsOf: marker) == Data("kept".utf8),
              try Data(contentsOf: pending.appendingPathComponent("backup.json")) == pendingMeta,
              try Data(contentsOf: live) == current else { return false }

        let disk = home.appendingPathComponent("disk"), identity = UUID().uuidString
        try fm.createDirectory(at: disk, withIntermediateDirectories: true)
        try BackupVolumeMarker(identity: identity, volumeName: "TestDisk").write(to: disk)
        let destination = BackupDestination(kind: .external, path: disk.path, identity: identity, volumeName: "TestDisk")
        return try await BackupStore.$destinationOverride.withValue(destination) {
            let archive = try await BackupStore.transferToDestination(forKey: key)
            guard archive.location == .destination else { return false }
            let bytes = try Data(contentsOf: archive.bundlePath)
            try fm.removeItem(at: target)
            guard try await refused(), !fm.fileExists(atPath: target.path) else { return false }
            return try Data(contentsOf: archive.bundlePath) == bytes
        }
    }
}
