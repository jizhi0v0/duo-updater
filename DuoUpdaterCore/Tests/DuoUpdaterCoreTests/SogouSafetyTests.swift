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

    @Test(arguments: ["SogouInput", "sOgOu"])
    func aliasStillOwnsItsIndependentPreferencesAndContainer(name: String) async throws {
        try await withStore { home in
            let owner = "org.example.inputmethod.Other"
            let pref = home.appendingPathComponent("Library/Preferences/" + owner + ".settings.plist")
            let container = home.appendingPathComponent("Library/Containers/" + owner)
            let words = container.appendingPathComponent("words")
            let shared = home.appendingPathComponent("Library/Application Support/" + name + "/control")
            let unrelated = home.appendingPathComponent("Library/Preferences/org.example.SogouInputControl.plist")
            let dir = InputMethodDataBackup.snapshotDirectory(forKey: "alias")
            let old = Data("old".utf8), now = Data("now".utf8)
            for file in [pref, words, shared, unrelated] { try write(now, file) }
            for invalid in ["", ".", "..", "../Preferences"] {
                #expect(InputMethodDataBackup.locations(bundleName: name, bundleID: invalid).isEmpty)
            }
            let found = InputMethodDataBackup.locations(bundleName: name, bundleID: owner)
            #expect(Set(found.map { $0.original.path }) == [pref.path, container.path])
            let entries = [["originalPath": pref.path, "storedName": "Preferences-" + pref.lastPathComponent],
                           ["originalPath": container.path, "storedName": "Containers-" + owner]]
            try write(old, dir.appendingPathComponent("Preferences-" + pref.lastPathComponent))
            try write(old, dir.appendingPathComponent("Containers-" + owner + "/words"))
            let manifest = dir.appendingPathComponent("userdata.json")
            for extra in [shared.deletingLastPathComponent(), unrelated] {
                let stored = extra == unrelated ? "Preferences-" + extra.lastPathComponent : "Application_Support-" + name
                let mixed = entries + [["originalPath": extra.path, "storedName": stored]]
                try write(try JSONSerialization.data(withJSONObject: ["savedAt": 0, "entries": mixed]), manifest)
                await #expect(throws: com_sogou_inputmethod_sogou.UnsafeRestore.self) {
                    try await InputMethodDataBackup.restore(forKey: "alias", from: dir, bundleName: name, bundleID: owner)
                }
                for file in [pref, words, shared, unrelated] { #expect(try Data(contentsOf: file) == now) }
            }
            try write(try JSONSerialization.data(withJSONObject: ["savedAt": 0, "entries": entries]), manifest)
            let restored = try await InputMethodDataBackup.restore(forKey: "alias", from: dir, bundleName: name, bundleID: owner)
            #expect(restored.count == 2)
            for file in [pref, words] { #expect(try Data(contentsOf: file) == old) }
            for file in [shared, unrelated] { #expect(try Data(contentsOf: file) == now) }
        }
    }

    @Test func aLinkedParentCannotHideASharedSecondEntry() async throws {
        try await withStore { home in
            let dir = InputMethodDataBackup.snapshotDirectory(forKey: "legacy")
            let prefs = home.appendingPathComponent("Library/Preferences")
            let alias = home.appendingPathComponent("Alias")
            let live = Data("live".utf8), old = Data("old".utf8)
            let first = prefs.appendingPathComponent("org.example.Safe.plist")
            let second = alias.appendingPathComponent("SogouServices.plist")
            try write(live, first)
            try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: prefs)
            try write(live, second)
            let entries = [["originalPath": first.path, "storedName": "Preferences-org.example.Safe.plist"],
                           ["originalPath": second.path, "storedName": "Alias-SogouServices.plist"]]
            for entry in entries { try write(old, dir.appendingPathComponent(entry["storedName"]!)) }
            try write(try JSONSerialization.data(withJSONObject: ["savedAt": 0, "entries": entries]),
                      dir.appendingPathComponent("userdata.json"))
            await #expect(throws: com_sogou_inputmethod_sogou.UnsafeRestore.self) {
                try await InputMethodDataBackup.restore(forKey: "legacy", from: dir)
            }
            for file in [first, second] { #expect(try Data(contentsOf: file) == live) }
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

#if os(macOS)
extension SogouSafetyTests {
    @Test func nativeUpdateRequiresCurrentPageOfferAndCanonicalCopy() throws {
        let path = SogouNativeUpdate.bundle
        let native = try #require(SogouNativeUpdate(offer(path, cached: false)))
        #expect(SogouNativeUpdate(offer(path, cached: true)) == nil)
        #expect(SogouNativeUpdate(offer(URL(fileURLWithPath: "/Applications/SogouInput.app"), cached: false)) == nil)
        let file = "autosetup6.25.5.12049_V10003_20261225_142904.zip.tmp"
        #expect(native.package(for: file)?.absoluteString == "https://pro.cdn.ime.sogou.com/" + file.dropLast(4))
        #expect(native.package(for: "../" + file) == nil)
        #expect(native.package(for: file.replacingOccurrences(of: "12049", with: "12048")) == nil)
        #expect(native.package(for: file + "?query") == nil)
    }

    @Test func competingOrRetiredServicePreventsBroadcast() {
        typealias Native = SogouNativeUpdate
        func service(_ root: String, pid: pid_t) -> NestedAppGuard.RunningProcess {
            .init(pid: pid, parentPID: 1, executablePath: root + "/Contents/SogouServices", isRegularApp: false, userID: getuid())
        }
        let correct = service(Native.bundle.path, pid: 55)
        let other = service("/Applications/SogouInput.app", pid: 66)
        #expect(Native.receivers([correct], matches: { _, _ in true }) == ["SogouServices": 55])
        #expect(Native.receivers([correct, other], matches: { _, _ in true }) == nil)
        #expect(Native.receivers([correct], matches: { _, _ in false }) == nil)
    }
}
#endif
