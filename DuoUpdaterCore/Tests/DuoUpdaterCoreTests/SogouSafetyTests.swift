import Foundation
import Testing
@testable import DuoUpdaterCore

@Suite struct SogouSafetyTests {
    private let id = "com.sogou.inputmethod.sogou"
    private let old = "6.25.4.12030"
    private let current = "6.25.5.12049"

    private func offer(_ path: URL, cached: Bool) -> UpdateResult {
        let page = URL(string: "https://shurufa.sogou.com/mac")
        let archive = URL(string: "https://example.invalid/autosetup6.25.5.12049.zip")
        let remote = RemoteVersion(shortVersion: current, version: nil, downloadURL: cached ? archive : page,
            pageURL: cached ? archive : page, sourceName: "Vendor", requiresManualInstaller: !cached,
            vendorInstallerKind: cached ? .zip : nil, contentsArchivePattern: cached ? #"^Contents[0-9.]+\.zip$"# : nil)
        let app = InstalledApp(name: "SogouInput", bundleID: id, shortVersion: old,
            buildVersion: "12030", path: path, isMASApp: false, sparkleFeedURL: nil)
        return UpdateResult(app: app, remote: remote, status: UpdateChecker.evaluate(installed: app, remote: remote))
    }

    @Test(arguments: [false, true])
    func detectionSurvivesWithoutAllowingACachedInstall(cached: Bool) async throws {
        let settings = UpdateSettings(appStoreUpdateStrategy: .full, vendorInstallPolicy: .alwaysOverwrite)
        let environment = InstallEnvironment(isHelperEnabled: false, runningAppPaths: [], stagedSelfUpdates: [:])
        let coordinator = InstallCoordinator(permits: InstallPermits(downloads: 1, applies: 1))
        for path in ["/Library/Input Methods/SogouInput.app", "/Example/Library/Input Methods/SogouInput.app",
                     "/Library/Input Methods/Renamed.app", "/Applications/SogouInput.app"] {
            let result = offer(URL(fileURLWithPath: path), cached: cached)
            try #require(result.hasUpdate)
            #expect(!UpdatePolicy.canAutoInstall(result, settings: settings, environment: environment))
            #expect(!UpdatePolicy.requiresInstaller(result, environment: environment))
            let facts = RowActionControls.Facts(result: result, installCancel: nil, retryPausedUntil: nil, helperEnabled: false)
            for surface in RowActionControls.Surface.allCases {
                let controls = RowActionControls.resolve(.updateAvailable(.detectionOnly), facts: facts, surface: surface)
                #expect(controls.detectionOnly == .openPage(URL(string: "https://shurufa.sogou.com/mac")!))
            }
            #expect(OneClickGateRegistry.mutablePathRefusal(for: result.app, offering: result.remote) != nil)
            await #expect(throws: OneClickGateRegistry.Withheld.self) {
                _ = try await coordinator.perform(result, route: .vendor, installedPopulation: [result.app],
                    digestOnlyAllowed: false, progress: { _ in })
            }
        }
    }

    private func withStore(_ body: (URL) async throws -> Void) async throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: home) }
        try await BackupStore.$rootOverride.withValue(home.appendingPathComponent("store")) {
            try await BackupStore.$destinationOverride.withValue(.local) {
                try await InputMethodDataBackup.$homeOverride.withValue(home) {
                    try await body(home)
                }
            }
        }
    }

    private func write(_ data: Data, _ target: URL) throws {
        try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: target)
    }

    private func package(_ version: String, id: String? = nil) throws -> Data {
        try PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": id ?? self.id,
            "CFBundleShortVersionString": version, "CFBundleVersion": String(version.split(separator: ".").last!)],
            format: .xml, options: 0)
    }

    @Test(arguments: [true, false])
    func retainedDownloadChecksTheActualTargetAndPayload(stagedIsSogou: Bool) async throws {
        try await withStore { home in
            let target = home.appendingPathComponent("Renamed.app")
            let staged = home.appendingPathComponent("Replacement.app")
            let path = "Contents/Info.plist"
            let other = "org.example.other"
            let before = try package(old, id: stagedIsSogou ? other : id)
            try write(before, target.appendingPathComponent(path))
            try write(try package(current, id: stagedIsSogou ? id : other), staged.appendingPathComponent(path))
            let app = InstalledApp(name: "Renamed", bundleID: other, shortVersion: old, buildVersion: nil,
                                   path: target, isMASApp: false, sparkleFeedURL: nil)
            let cached = offer(target, cached: true)
            let row = UpdateResult(app: app, remote: cached.remote, status: cached.status)
            await #expect(throws: OneClickGateRegistry.Withheld.self) {
                try await VendorInstaller().installApp(staged, over: row, stagedCheck: nil, refuseElevation: true)
            }
            #expect(try Data(contentsOf: target.appendingPathComponent(path)) == before)
        }
    }

    @Test func oldSharedSnapshotCannotWriteEvenItsFirstEntry() async throws {
        try await withStore { home in
            let directory = InputMethodDataBackup.snapshotDirectory(forKey: "legacy")
            let support = home.appendingPathComponent("Library/Application Support/Sogou")
            let sibling = support.appendingPathComponent("duo-control/CONTROL")
            let preference = home.appendingPathComponent("Library/Preferences/org.example.SogouControl.plist")
            let neutral = home.appendingPathComponent("Library/Preferences/org.example.Neutral.plist")
            // This historical manifest must stay independent of today's discovery.
            let entries = [["originalPath": preference.path, "storedName": "Preferences-org.example.SogouControl.plist"],
                           ["originalPath": support.path, "storedName": "Application_Support-Sogou"]]
            try write(Data("before".utf8), directory.appendingPathComponent("Application_Support-Sogou/duo-control/CONTROL"))
            try write(Data("before".utf8), directory.appendingPathComponent("Preferences-org.example.SogouControl.plist"))
            let json = try JSONSerialization.data(withJSONObject: ["savedAt": 0, "entries": entries])
            try write(json, directory.appendingPathComponent("userdata.json"))
            for target in [sibling, preference, neutral] { try write(Data("live".utf8), target) }
            await #expect(throws: com_sogou_inputmethod_sogou.UnsafeRestore.self) {
                try await InputMethodDataBackup.restoreReporting(forKey: "legacy", from: directory,
                    bundleName: "Renamed", bundleID: id)
            }
            await #expect(throws: com_sogou_inputmethod_sogou.UnsafeRestore.self) {
                try await InputMethodDataBackup.restore(forKey: "legacy", from: directory)
            }
            for target in [sibling, preference, neutral] {
                #expect(try Data(contentsOf: target) == Data("live".utf8))
            }
            #expect(try Data(contentsOf: directory.appendingPathComponent("userdata.json")) == json)
        }
    }

    @Test func pendingCannotReplaceAnOlderGenerationAndExternalArchivesStayIntact() async throws {
        try await withStore { home in
            let fm = FileManager.default
            let app = home.appendingPathComponent("Library/Input Methods/Renamed.app")
            let key = BackupStore.key(bundleID: id, path: app)
            let live = app.appendingPathComponent("Contents/Info.plist")
            let bytes = try package(current)
            try write(bytes, live)
            let generation = BackupStore.root.appendingPathComponent(key)
            let pending = BackupStore.pendingBackupsRoot.appendingPathComponent(key)
            let meta = try JSONSerialization.data(withJSONObject: ["originalPath": app.path,
                "bundleName": app.lastPathComponent, "savedAt": 0, "version": old])
            for dir in [generation, pending] {
                try write(meta, dir.appendingPathComponent("backup.json"))
                try write(try package(old), dir.appendingPathComponent("Renamed.app/Contents/Info.plist"))
            }
            let marker = generation.appendingPathComponent("CONTROL")
            try write(Data("kept".utf8), marker)
            #expect(await BackupStore.settlePending(forKey: key) == .promotionFailed)
            #expect(try Data(contentsOf: marker) == Data("kept".utf8))
            #expect(fm.fileExists(atPath: pending.path))

            let disk = home.appendingPathComponent("disk")
            try fm.createDirectory(at: disk, withIntermediateDirectories: true)
            let identity = UUID().uuidString
            try BackupVolumeMarker(identity: identity, volumeName: "TestDisk").write(to: disk)
            let destination = BackupDestination(kind: .external, path: disk.path, identity: identity, volumeName: "TestDisk")
            try await BackupStore.$destinationOverride.withValue(destination) {
                let archive = try await BackupStore.transferToDestination(forKey: key)
                try #require(archive.location == .destination)
                let original = try Data(contentsOf: archive.bundlePath)
                try fm.removeItem(at: app)
                await #expect(throws: com_sogou_inputmethod_sogou.UnsafeRestore.self) {
                    try await BackupStore.restore(forKey: key, over: app)
                }
                #expect(!fm.fileExists(atPath: app.path))
                #expect(try Data(contentsOf: archive.bundlePath) == original)
            }
        }
    }

    @Test(arguments: ["selected", "no-snapshot", "missing", "external", "rollback", "changed-owner"])
    func historyCannotDowngradeBeforeRefusal(mode: String) async throws {
        try await withStore { home in
            let location = mode == "external" ? "Applications/Renamed.app" : "Library/Input Methods/SogouInput.app"
            let app = home.appendingPathComponent(location)
            let key = BackupStore.key(bundleID: id, path: app)
            let root = mode == "rollback" ? BackupStore.rollbackPointsRoot : BackupStore.root
            let generation = root.appendingPathComponent(key)
            let source = generation.appendingPathComponent(app.lastPathComponent + "/Contents/Info.plist")
            let target = app.appendingPathComponent("Contents/Info.plist")
            let before = try package(old, id: mode == "changed-owner" ? "org.example.other" : nil)
            let live = try package(current)
            try write(before, source)
            if mode != "missing" { try write(live, target) }
            // Pre-policy sidecar without a bundle ID. Use the actual unpacked identity.
            let meta = try JSONSerialization.data(withJSONObject: ["originalPath": app.path,
                "bundleName": app.lastPathComponent, "savedAt": 0, "version": old,
                "purpose": mode == "rollback" ? "installRollbackPoint" : "userBackup"])
            try write(meta, generation.appendingPathComponent("backup.json"))
            let selected = mode == "selected" ? BackupStore.backup(forKey: key) : nil
            if mode == "selected" { try #require(selected != nil) }
            await #expect(throws: com_sogou_inputmethod_sogou.UnsafeRestore.self) {
                try await BackupStore.restoreReportingUserData(forKey: key, over: app,
                    from: mode == "rollback" ? .installRollbackPoint : .userBackup, matching: selected)
            }
            #expect(try Data(contentsOf: source) == before)
            if mode == "missing" { #expect(!FileManager.default.fileExists(atPath: app.path)) }
            else { #expect(try Data(contentsOf: target) == live) }
            await #expect(throws: BackupStore.BackupError.self) {
                try await BackupStore.savePending(appPath: app, key: key, version: current,
                    bundleID: mode == "missing" ? id : "org.example.stale")
            }
            #expect(try Data(contentsOf: source) == before)
        }
    }
}
