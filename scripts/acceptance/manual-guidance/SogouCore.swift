
// Compiled only into the private Core export. Build historical records by
// hand because production must no longer create Sogou backups.
public struct SogouProbe {
    public enum Scenario: Sendable { case retained(UpdateResult), sharedData, history(@Sendable () async -> Bool) }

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
                        case .history(let inspect): try await probe.history(inspect)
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
        let owner = "org.example.Control"
        let container = home.appendingPathComponent("Library/Containers/" + owner)
        let words = container.appendingPathComponent("words")
        let matched = home.appendingPathComponent("Library/Preferences/org.example.SogouInputControl.plist")
        let support = home.appendingPathComponent("Library/Application Support/Sogou")
        let sibling = support.appendingPathComponent("duo-control/CONTROL")
        let old = Data("A".utf8), live = Data("B".utf8)
        for url in [prefs, matched, sibling, words] { try put(live, at: url) }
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
        for invalid in ["", ".", "..", "../Preferences"] {
            guard InputMethodDataBackup.locations(bundleName: "SogouInput", bundleID: invalid).isEmpty else { return false }
        }
        let found = InputMethodDataBackup.locations(bundleName: "SogouInput", bundleID: owner)
        guard Set(found.map { $0.original.path }) == [prefs.path, container.path] else { return false }
        let alias = home.appendingPathComponent("Alias")
        try fm.createSymbolicLink(at: alias, withDestinationURL: matched.deletingLastPathComponent())
        let linked = alias.appendingPathComponent(matched.lastPathComponent)
        try put(old, at: dir.appendingPathComponent("Alias-" + linked.lastPathComponent))
        for second in [["originalPath": linked.path, "storedName": "Alias-" + linked.lastPathComponent],
                       ["originalPath": support.path, "storedName": shared],
                       ["originalPath": matched.path, "storedName": matchedName]] {
            let bytes = try JSONSerialization.data(withJSONObject: ["savedAt": 0, "entries": [first, second]])
            try put(bytes, at: manifest)
            do {
                _ = try await InputMethodDataBackup.restore(forKey: key, from: dir)
                return false
            } catch is com_sogou_inputmethod_sogou.UnsafeRestore {}
            do {
                _ = try await InputMethodDataBackup.restoreReporting(forKey: key, from: dir,
                                                                     bundleName: "SogouInput", bundleID: owner)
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
        let neutral = try await InputMethodDataBackup.restore(forKey: key, from: dir)
        guard neutral.count == 1, try Data(contentsOf: prefs) == old else { return false }
        try put(live, at: prefs)
        let folder = ["originalPath": container.path, "storedName": "Containers-" + owner]
        try put(old, at: dir.appendingPathComponent("Containers-" + owner + "/words"))
        try put(try JSONSerialization.data(withJSONObject: ["savedAt": 0, "entries": [first, folder]]), at: manifest)
        let restored = try await InputMethodDataBackup.restoreReporting(forKey: key, from: dir,
                                                                       bundleName: "SogouInput", bundleID: owner)
        return try restored.locations.count == 2 && restored.missing == 0 && Data(contentsOf: prefs) == old
            && Data(contentsOf: words) == old && Data(contentsOf: matched) == live && Data(contentsOf: sibling) == live
    }

    private func history(_ inspect: @Sendable () async -> Bool) async throws -> Bool {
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
        guard await BackupStore.$knownDisksOverride.withValue([], operation: { await inspect() }) else { return false }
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
            guard archive.location == .destination,
                  await BackupStore.$knownDisksOverride.withValue([destination], operation: { await inspect() }) else { return false }
            let bytes = try Data(contentsOf: archive.bundlePath)
            try fm.removeItem(at: target)
            guard try await refused(), !fm.fileExists(atPath: target.path) else { return false }
            return try Data(contentsOf: archive.bundlePath) == bytes
        }
    }
}

extension SogouProbe {
    // Only transport is simulated. Unexpected requests (including the ZIP)
    // never leave the private session.
    private final class Responses: URLProtocol, @unchecked Sendable {
        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
        override func stopLoading() {}
        override func startLoading() {
            let contentType: String
            let bytes: Data
            switch request.url?.absoluteString {
            case "https://macime.sogou.com/macversion.txt?v=0.0.0.1&sv=27.0&s=0":
                contentType = "text/plain"
                bytes = Data(("[product0]\npid=0\nversion=6.25.5.12049\nmd5=\n"
                    + "update_pack_url=https://example.invalid/autosetup6.25.5.12049.zip\r\n[end]\nend=1\n").utf8)
            case "https://pinyin.sogou.com/mac/update_log.php":
                contentType = "text/html;charset=gbk"
                let gbk = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(
                    CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)))
                bytes = """
                <p class="post_message"><span class="post_type">搜狗输入法 for Mac touchbar7.0.0</span>
                <span class="post_time">2026-12-02</span></p><p class="type_mes"><br>1、其他版本</p>
                <p class="post_message"><span class="post_type">搜狗输入法 for Mac 6.25.5</span>
                <span class="post_time">2026-12-01</span></p><p class="type_mes"><br/>1、修复部分已知问题</p>
                """.data(using: gbk)!
            default:
                client?.urlProtocol(self, didFailWithError: URLError(.unsupportedURL))
                return
            }
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: "HTTP/1.1",
                                           headerFields: ["Content-Type": contentType])!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: bytes)
            client?.urlProtocolDidFinishLoading(self)
        }
    }

    public static func discovered() async -> (InstalledApp, RemoteVersion)? {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [Responses.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let source = VendorProbeSource(session: session)
        func installed(_ build: String) -> InstalledApp {
            InstalledApp(name: "SogouInput", bundleID: "com.sogou.inputmethod.sogou", shortVersion: "6.25.5." + build,
                         buildVersion: build, path: DuoStateDirectory.base.appendingPathComponent("SogouInput.app"),
                         isMASApp: false, sparkleFeedURL: nil)
        }
        let app = installed("12048")
        let page = URL(string: "https://shurufa.sogou.com/mac")
        guard let probe = VendorProbeRegistry.recipes.first(where: { $0.bundleID == app.bundleID }), probe.install == nil,
              let remote = await source.probeDiagnostic(for: app)?.remote,
              remote.shortVersion == "6.25.5.12049", remote.requiresManualInstaller,
              remote.downloadURL == page, remote.pageURL == page, remote.vendorInstallerKind == nil,
              remote.nestedArchivePath == nil, remote.contentsArchivePattern == nil,
              remote.changelogURL?.absoluteString == "https://pinyin.sogou.com/mac/update_log.php" else { return nil }
        let status = UpdateChecker.evaluate(installed: app, remote: remote)
        let row = UpdateResult(app: app, remote: remote, status: status)
        guard status == .updateAvailable(latest: "6.25.5.12049"),
              UpdateChecker.evaluate(installed: installed("12049"), remote: remote) == .upToDate,
              UpdateChecker.evaluate(installed: installed("12050"), remote: remote) == .upToDate,
              let recipe = ChangelogRecipeSelection.recipe(for: row),
              let notes = await ChangelogService.loadUncached(recipe,
                  feedPage: ChangelogRecipeSelection.feedPage(for: row, recipe: recipe), session: session),
              notes.entries.map(\.version) == ["6.25.5"],
              notes.entries.first?.items == ["修复部分已知问题"] else { return nil }
        return (app, remote)
    }
}

// These inputs are compiled only into the signed acceptance export. Never
// launch the real input source, signal a PID or post to a real receiver.
public enum SogouLab {
    public enum Phase: Sendable {
        case ready, noInput, noService, duplicate, stale, moved, badSigner, badBuild
        case badApp, badManager, badTarget, missingReplacement
        case unknownLength, staging, wrongBuild, oldService, stillAlive, complete, expired
    }
    public struct State: Sendable {
        public var phase: Phase = .ready
        public var launches = 0, notices = 0, checks = 0, heads = 0, signals = 0
        public var resumedSearch = false
        public var invalid = false
    }
    static let store = Mutex(State())
    public static var state: State { store.withLock { $0 } }
    public static func set(_ phase: Phase, reset: Bool = false) {
        store.withLock { if reset { $0 = State() }; $0.phase = phase }
    }
    public static let folder = URL(fileURLWithPath: CLIToolProcesses.realpath(DuoStateDirectory.base.path)
                                   ?? DuoStateDirectory.base.path).appendingPathComponent("native-transfer")
    static let origin = ContinuousClock.now
    static var now: ContinuousClock.Instant { state.phase == .expired ? origin + .seconds(601) : origin }
    static let fileID = CLIToolProcesses.FileID(device: 1, inode: 100)
    static func mapped(_ pid: pid_t) -> CLIToolProcesses.FileID? {
        state.phase == .stale && pid == 11 ? .init(device: 1, inode: 99) : fileID
    }
    static func resolve(_ path: String) -> String { state.phase == .moved ? "/moved" : path }
    public static func prepare() async throws {
        for variant in ["Before", "After"] {
            guard let archive = Bundle.main.url(forResource: "Input" + variant, withExtension: "zip") else {
                throw CocoaError(.fileNoSuchFile)
            }
            let work = folder.appendingPathComponent(variant)
            try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
            let app = try await ArchiveExtractor.extractApp(from: archive, workDir: work)
            try FileManager.default.moveItem(at: app, to: folder.appendingPathComponent(variant + ".app"))
        }
    }
    static var app: URL {
        let switched = [Phase.wrongBuild, .badTarget, .oldService, .missingReplacement,
                        .stillAlive, .complete, .expired].contains(state.phase)
        return folder.appendingPathComponent(switched ? "After.app" : "Before.app")
    }
    static var plist: [String: Any] {
        var info = SignatureVerifier.infoPlist(of: app)
        if info["CFBundleIdentifier"] as? String == "com.duoupdater.acceptance.input" {
            info["CFBundleIdentifier"] = "com.sogou.inputmethod.sogou"
        }
        if [Phase.badBuild, .wrongBuild].contains(state.phase) { info["CFBundleVersion"] = "99" }
        return info
    }
    // Translate only the identity constants. Security.framework evaluates
    // the production requirement and checks each actual signed executable.
    static func rule(_ original: String) -> String {
        guard let team = try? SignatureVerifier.teamIdentifier(at: Bundle.main.bundleURL) else { return original }
        return original.replacingOccurrences(of: "DFD88F82SU", with: team)
            .replacingOccurrences(of: "com.sogou.inputmethod.sogou", with: "com.duoupdater.acceptance.input")
            .replacingOccurrences(of: "SogouServices", with: "com.duoupdater.acceptance.service")
            .replacingOccurrences(of: "com.sogou.SogouTaskManager", with: "com.duoupdater.acceptance.task")
    }
    static func physical(_ url: URL) -> URL {
        let service = app.appendingPathComponent("Contents/SogouServices")
        let manager = app.appendingPathComponent("Contents/SogouTaskManager.app")
        switch url.lastPathComponent {
        case "SogouInput.app": return state.phase == .badApp ? manager : app
        case "SogouServices": return [.badSigner, .badTarget].contains(state.phase) ? manager : service
        case "SogouTaskManager.app": return state.phase == .badManager ? service : manager
        default: return folder.appendingPathComponent("unknown")
        }
    }
    public static func rejectsEarlierWrite(_ file: URL) throws -> Bool {
        let t = Date(timeIntervalSince1970: 1_700_000_000.125)
        try FileManager.default.setAttributes([.modificationDate: t], ofItemAtPath: file.path)
        return SogouNativeUpdate.bytes(file, since: t.addingTimeInterval(0.25)) == nil
            && SogouNativeUpdate.bytes(file, since: t.addingTimeInterval(-0.25)) != nil
    }
    static var processes: [NestedAppGuard.RunningProcess] {
        let phase = state.phase
        func process(_ pid: pid_t, _ file: String, root: String = "/Library/Input Methods") -> NestedAppGuard.RunningProcess {
            .init(pid: pid, parentPID: 1, executablePath: root + "/SogouInput.app/Contents/" + file,
                  isRegularApp: false, userID: getuid())
        }
        if phase == .missingReplacement { return [process(21, "MacOS/SogouInput")] }
        if [.wrongBuild, .badTarget, .stillAlive, .complete, .expired].contains(phase) { return [process(22, "SogouServices")] }
        var rows = [process(12, "SogouTaskManager.app/Contents/MacOS/SogouTaskManager")]
        if phase != .noInput { rows.append(process(10, "MacOS/SogouInput")) }
        if phase != .noService { rows.append(process(11, "SogouServices")) }
        if phase == .duplicate { rows.append(process(13, "SogouServices", root: "/Applications")) }
        return rows
    }
    static func launch(_ url: URL, activates: Bool) {
        store.withLock {
            $0.launches += 1
            if activates || url.path != "/Library/Input Methods/SogouInput.app" { $0.invalid = true }
        }
    }
    static func postNotificationName(_ name: Notification.Name, object: String?, userInfo: [AnyHashable: Any]?,
                                     deliverImmediately: Bool) {
        store.withLock {
            $0.notices += 1
            if name.rawValue != "kSogouNotifyRemoteVersion" || object != nil || userInfo != nil ||
                !deliverImmediately || $0.phase != .ready { $0.invalid = true }
        }
    }
    static func signal(_ pid: pid_t, _ value: Int32) -> Int32 {
        let alive = store.withLock {
            if value != 0 { $0.signals += 1 }
            return $0.phase == .stillAlive && pid == 12
        }
        if alive { return 0 }
        errno = ESRCH
        return -1
    }
    public static func detectsQuit() -> Bool {
        _ = signal(10, SIGTERM)
        return state.signals == 1
    }
    static func staging(_ path: String) -> CLIToolProcesses.FileID? {
        guard path == "/Library/Input Methods/SogouInput.app/Contents6.25.5.12049" else { return nil }
        // A leftover stage exists before the click and throughout transfer.
        return .init(device: 1, inode: state.phase == .staging ? 201 : 200)
    }
    static func downloadNames(atPath path: String) throws -> [String] {
        let names = try FileManager.default.contentsOfDirectory(atPath: path)
        store.withLock {
            if $0.phase == .unknownLength && $0.heads == 1 { $0.resumedSearch = true }
        }
        return names
    }
    static func head(_ request: URLRequest) -> Int64?? {
        store.withLock {
            $0.heads += 1
            if request.httpMethod != "HEAD" || request.url?.absoluteString !=
                "https://pro.cdn.ime.sogou.com/autosetup6.25.5.12049_V10003_20261225_142904.zip" { $0.invalid = true }
            return .some($0.phase == .unknownLength ? nil : 100)
        }
    }
    public static func checked(_ targets: [UpdateResult]) -> [UpdateResult]? {
        guard targets.count == 1, let row = targets.first,
              row.id == "/Library/Input Methods/SogouInput.app", let remote = row.remote else { return nil }
        store.withLock {
            $0.checks += 1
            if $0.phase != .complete { $0.invalid = true }
        }
        let info = plist
        let copy = InstalledApp(name: row.app.name, bundleID: info["CFBundleIdentifier"] as? String,
                                shortVersion: info["CFBundleShortVersionString"] as? String,
                                buildVersion: info["CFBundleVersion"] as? String, path: row.app.path,
                                isMASApp: false, sparkleFeedURL: nil)
        return [UpdateResult(app: copy, remote: remote, status: UpdateChecker.evaluate(installed: copy, remote: remote))]
    }
}
