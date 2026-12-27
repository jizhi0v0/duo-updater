
// Appended to the exported InputMethodTransition.swift, never the shipping module.
extension InputMethodHandoff {
    public static func hasQuitAuthority(_ request: Request) -> Bool { request.mayQuit }

    public static func permitsExchange(_ app: InstalledApp, _ snapshot: [NestedAppGuard.RunningProcess]) -> Bool {
        processRefusal(for: app, processes: snapshot, beforeExchange: true) == nil
    }

    static func fixturePayload() -> [String: Any] {
        ["CFBundleIdentifier": "com.bytedance.inputmethod.doubaoime", "CFBundleExecutable": "DoubaoIme",
         "CHANNEL_NAME": "release", "CFBundleVersion": "1", "CFBundleShortVersionString": "1.2.1",
         "Wave Build Version Number": "1020102"]
    }

    @MainActor public static func checkVendorFixture(_ result: UpdateResult) async throws -> Bool {
        var info: [String: Any] = ["CFBundleIdentifier": "com.bytedance.inputmethod.doubaoime",
                                   "CFBundleExecutable": "DoubaoIme", "CHANNEL_NAME": "release",
                                   "CFBundleVersion": "1", "CFBundleShortVersionString": "1.0.2",
                                   "Wave Build Version Number": 1000207]
        let team = "96L78H6LMH"
        guard matchesInstalledCopy(result.app, info: info, team: team),
              !matchesInstalledCopy(result.app, info: info, team: "OTHER") else { return false }
        info = fixturePayload()
        guard !matchesInstalledCopy(result.app, info: info, team: team) else { return false }
        try checkPayload(info, for: result)
        for (key, value) in [("Wave Build Version Number", "1020103"), ("CHANNEL_NAME", "beta"),
                             ("CFBundleShortVersionString", "1.0.2"), ("CFBundleExecutable", "Other")] {
            var changed = info
            changed[key] = value
            do {
                try checkPayload(changed, for: result)
                return false
            } catch VendorInstaller.InstallError.packageVersionMismatch { }
        }

        // Even a signed app must be refused if it is not the artifact whose
        // signature the installer pinned. Use our own signature and a nonexistent
        // target in the isolated state directory, never a live input method.
        let url = Bundle.main.bundleURL
        guard try SignatureVerifier.verifyCodeSignatureCapturingCdhash(appAt: url) != nil,
              let plan = Request(for: result, observed: [], permits: { false }) else { return false }
        let target = DuoStateDirectory.base.appendingPathComponent("Absent.app")
        let app = InstalledApp(name: "Absent", bundleID: result.app.bundleID, shortVersion: "1.0.2",
                               buildVersion: "1000207", path: target, isMASApp: false, sparkleFeedURL: nil)
        let fixture = UpdateResult(app: app, remote: result.remote, status: result.status)
        do {
            try await $request.withValue(plan) {
                try await VendorInstaller().installApp(url, over: fixture,
                    stagedCheck: .init(text: "never", pinnedCdhash: "wrong"), refuseElevation: true)
            }
            return false
        } catch InPlaceSwap.SwapError.invalidTarget(let reason) {
            return reason.contains("input method download") && !FileManager.default.fileExists(atPath: target.path)
        }
    }
}

extension InputMethodHandoff.Request {
    public static func failedRecovery(_ result: UpdateResult, applied: Bool) async -> (InputMethodHandoff.Request, InstallCoordinator.Outcome)? {
        guard let plan = Self(for: result, observed: [], permits: { false }) else { return nil }
        plan.recoveryHashes = ("missing-old", "missing-new")
        await plan.restore(result.app, applied: applied)
        guard plan.needsManualRecovery else { return nil }
        var outcome = InstallCoordinator.Outcome(bytesDownloaded: 0, finalHost: nil, stagedPackageURL: nil, applied: applied)
        if applied { outcome.appNotRestored = result.app.name }
        return (plan, outcome)
    }

    public static func checkRecoveryFixture(_ result: UpdateResult) async throws -> Bool {
        // The already-running signed probe is the entire recovery fixture.
        // Neither a real installed input method nor its original PID is used.
        let url = Bundle.main.bundleURL
        let app = InstalledApp(name: "Acceptance", bundleID: Bundle.main.bundleIdentifier,
                               shortVersion: "1", buildVersion: "1", path: url,
                               isMASApp: false, sparkleFeedURL: nil)
        guard let pin = try SignatureVerifier.verifyCodeSignatureCapturingCdhash(appAt: url),
              AppRestarter.runningInstances(of: app).contains(where: { $0.processIdentifier == getpid() })
        else { return false }
        for applied in [false, true] {
            for valid in [false, true] {
                guard let plan = Self(for: result, observed: [], permits: { false }) else { return false }
                // Seed exactly the state left by an accepted quit. Cancellation
                // must not skip validation, even when a process is already back.
                plan.recoveryHashes = applied == valid ? ("different", pin) : (pin, "different")
                let recovered = await Task { @MainActor in
                    withUnsafeCurrentTask { $0?.cancel() }
                    await plan.restore(app, applied: applied)
                    return Task.isCancelled && plan.recoveryHashes == nil && plan.needsManualRecovery == !valid
                }.value
                guard recovered else { return false }
            }
        }
        return true
    }
}

import Synchronization

extension InputMethodHandoff {
    public enum ProbeCase: Sendable {
        case running, cancellation, stopped, startedWhileStaged, cli, relaunched, settings, writer
        case cliLateService, cliPin, cliWrongBuild, cliVendorStage, plannedQuit, secondCopy, unlinkedCopy
        case damagedBeforeQuit, changedBeforeQuit, damagedAfterQuit, damagedAfterSwap
    }
}

// One synthetic OS per sequential acceptance child. The coordinator also
// reads it from Dispatch queues, which do not inherit task-local values.
enum ProbeOS {
    typealias Scenario = InputMethodHandoff.ProbeCase
    enum Product: Sendable {
        case doubao, weType, qianwen

        var executable: String {
            switch self {
            case .doubao: "DoubaoIme"
            case .weType: "WeType"
            case .qianwen: "QianwenIME"
            }
        }
        var bundleID: String {
            switch self {
            case .doubao: "com.bytedance.inputmethod.doubaoime"
            case .weType: "com.tencent.inputmethod.wetype"
            case .qianwen: "com.qianwen.inputmethod.desktopime"
            }
        }
        var team: String {
            switch self {
            case .doubao: "96L78H6LMH"
            case .weType: "88L2Q4487U"
            case .qianwen: "8T9NQJXDU3"
            }
        }
        var oldZip: String {
            switch self {
            case .doubao: "Original"
            case .weType: "WeTypeOld"
            case .qianwen: "QianwenOld"
            }
        }
        var newZip: String {
            switch self {
            case .doubao: "DoubaoNew"
            case .weType: "WeType"
            case .qianwen: "QianwenNew"
            }
        }
        var buildKey: String { self == .doubao ? "Wave Build Version Number" : "CFBundleVersion" }
        var oldBuild: String {
            switch self {
            case .doubao: "1000207"
            case .weType: "657"
            case .qianwen: "1.2.26.41"
            }
        }
        var newBuild: String {
            switch self {
            case .doubao: "1020102"
            case .weType: "702"
            case .qianwen: "1.3.10.76"
            }
        }
        var marketing: String {
            switch self {
            case .doubao: "1.2.1"
            case .weType: "3.0.4"
            case .qianwen: "1.3.10"
            }
        }
        var helper: String {
            self == .doubao
                ? "Frameworks/Parfait.framework/Versions/A/Resources/parfait_crash_handler"
                : "PlugIns/WeTypeFinderSync.appex/Contents/MacOS/WeTypeFinderSync"
        }
        var settings: String {
            if self == .qianwen { return "Helpers/QianwenIMEService.app/Contents/MacOS/QianwenIMEService" }
            return self == .doubao
                ? "Applications/DoubaoImeSettings.app/Contents/MacOS/DoubaoImeSettings"
                : "MacOS/WeTypeSettings.app/Contents/MacOS/WeTypeSettings"
        }
    }
    static var product: Product { state.withLock { $0.product } }
    static var logicalPath: String { "/Library/Input Methods/" + product.executable + ".app" }
    static let fixtureID = "com.duoupdater.acceptance.ime-fixture"
    static var root: URL { DuoStateDirectory.base.appendingPathComponent("IME") }
    static var installed: URL { root.appendingPathComponent(String(logicalPath.dropFirst())) }
    struct Failure: Error {}
    struct State: Sendable {
        var product: Product = .doubao
        var scenario: Scenario = .running
        var running = true
        var restore: InputMethodHandoff.RestoreCase?
        var applying = false
        var fetched = false
        var events: [String] = []
        var beforeStaging = false
        var whileStaged = false
        var sawMain = false
        var damaged = false
    }
    static let state = Mutex(State())

    // A detached path-facts refresh can outlive the current scenario.
    // Never depend on the mutable selected product for this lookup.
    static func permissionPath(_ target: URL) -> String {
        let path = "Library/Input Methods/" + Product.qianwen.executable + ".app"
        return target.path == "/" + path ? root.appendingPathComponent(path).path : target.path
    }

    static func physical(_ url: URL) -> URL { url.path == logicalPath ? installed : url }
    static func destination(_ url: URL) throws -> URL {
        let path = physical(url)
        // A missing target and its existing parent may otherwise disagree
        // about /private/tmp versus /tmp. Resolve their existing ancestors.
        guard NestedAppGuard.resolvedPath(path.path).hasPrefix(NestedAppGuard.resolvedPath(DuoStateDirectory.base.path) + "/")
        else { throw Failure() }
        return path
    }

    // Both applications have genuine signatures, the same test identity and
    // different CDHashes. Project only that identity onto the vendor's fields.
    static func info(of url: URL) -> [String: Any] {
        var values = SignatureVerifier.infoPlist(of: physical(url))
        if values["CFBundleIdentifier"] as? String == fixtureID { values["CFBundleIdentifier"] = product.bundleID }
        return values
    }

    static func team(at url: URL) throws -> String? {
        let team = try SignatureVerifier.teamIdentifier(at: physical(url))
        guard let team, team == (try SignatureVerifier.teamIdentifier(at: Bundle.main.bundleURL)) else { return nil }
        return product.team
    }

    static func download(_ url: URL) throws -> DownloadedUpdate {
        let name = switch product {
        case .doubao: "Installer"
        case .weType: "WeType"
        case .qianwen: "QianwenInstaller"
        }
        let ext = product == .qianwen ? "dmg" : "zip"
        guard url.host == "example.invalid", let archive = Bundle.main.url(forResource: name, withExtension: ext)
        else { throw Failure() }
        state.withLock { $0.fetched = true }
        let work = root.appendingPathComponent("Download")
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: false)
        let copy = work.appendingPathComponent("Installer." + ext)
        try FileManager.default.copyItem(at: archive, to: copy)
        return DownloadedUpdate(archiveURL: copy, bytesDownloaded: 0, workDir: work)
    }

    static func signatureRead(_ url: URL) -> URL {
        if url.path == logicalPath {
            let invalidate = state.withLock {
                $0.events.append("verify")
                return $0.scenario == .damagedAfterSwap && $0.whileStaged
            }
            if state.withLock({ $0.restore == .redirectedBeforeQuit }) {
                // Preparation has finished. Change the journal parent during
                // the last signature read before the normal quit request.
                let parent = root.appendingPathComponent("Library/Application Support/DuoUpdater/Input Method Restores")
                try? FileManager.default.createSymbolicLink(
                    at: parent, withDestinationURL: root.appendingPathComponent("Unrelated"))
            }
            if invalidate { damageSeal() }
        }
        return physical(url)
    }

    static func damageSeal() {
        // Keep the plist parseable but invalidate its signature in this copy.
        let plist = installed.appendingPathComponent("Contents/Info.plist")
        do {
            var data = try Data(contentsOf: plist)
            data.append(10)
            try data.write(to: plist, options: .atomic)
            state.withLock { $0.damaged = true }
        } catch { /* missing damage is an assertion failure below */ }
    }

    static func progress(_ stage: InstallStage) {
        guard case .installing = stage else { return }
        let scenario = state.withLock { $0.applying = true; return $0.scenario }
        if scenario == .damagedBeforeQuit { damageSeal() }
    }

    static var otherCopy: URL { root.appendingPathComponent("User/Library/Input Methods/Renamed.app") }
    static var vendorStage: URL { installed.appendingPathComponent("Contents_update") }

    static func snapshot(at path: URL? = nil) -> [NestedAppGuard.RunningProcess] {
        let staged = installed.appendingPathComponent(InPlaceSwap.rotationStagedName)
        let exchanging = FileManager.default.fileExists(atPath: staged.path)
        let live = state.withLock { data in
            if data.running { data.sawMain = true }
            if exchanging { data.whileStaged = true }
            else if data.applying && !data.running { data.beforeStaging = true }
            return data
        }
        func process(_ pid: pid_t, _ path: String, regular: Bool = false) -> NestedAppGuard.RunningProcess {
            .init(pid: pid, parentPID: 1, executablePath: path, isRegularApp: regular,
                  startedAt: Date(), userID: geteuid())
        }
        let contents = (path?.path ?? logicalPath) + "/Contents/"
        let main = contents + "MacOS/" + live.product.executable
        let settings = contents + live.product.settings
        // A stopped copy has no processes under its bundle, but enumeration
        // succeeded. A completely empty system snapshot must be refused.
        var processes = [process(1, "/sbin/launchd")]
        if live.running { processes.append(process(getpid(), main)) }
        if live.scenario == .changedBeforeQuit && live.applying { processes.append(process(82, settings)) }
        if live.scenario == .running && !live.running && live.product != .qianwen {
            processes.append(process(81, contents + live.product.helper))
        }
        if exchanging {
            let restored = live.restore != nil && (try? Data(contentsOf: words)) == Data("old".utf8)
            if live.scenario == .cliVendorStage || (live.restore == .qianwenVendorStage && restored) {
                try? FileManager.default.createDirectory(at: vendorStage, withIntermediateDirectories: false)
                try? Data("vendor".utf8).write(to: vendorStage.appendingPathComponent("payload"), options: .withoutOverwriting)
            }
            if live.scenario == .secondCopy || (live.restore == .qianwenSecondCopy && restored) {
                processes.append(process(88, otherCopy.path + "/Contents/" + live.product.settings, regular: true))
            }
            if live.scenario == .unlinkedCopy || (live.restore == .qianwenUnlinkedCopy && restored) {
                // The saved exec path outlives the removed copy. During Restore,
                // expose it only after the saved dictionary is already live.
                processes.append(.init(pid: 89, parentPID: 1, executablePath: nil,
                    launchedPath: otherCopy.path + "/Contents/" + live.product.settings,
                    isRegularApp: false, startedAt: Date(), userID: geteuid()))
            }
            if live.restore == .latePreference {
                try? Data("late".utf8).write(to: preference, options: .withoutOverwriting)
            }
            if live.restore == .updater {
                processes.append(process(86, contents + "MacOS/DoubaoImeUpdater"))
            }
            if live.restore == .lateWriter || live.restore == .qianwenWriter, (try? Data(contentsOf: words)) == Data("old".utf8) {
                processes.append(process(87, contents + live.product.settings))
            }
            switch live.scenario {
            case .relaunched, .startedWhileStaged: processes.append(process(83, main))
            // Regular settings windows pass the generic nested-app filter.
            // The input method's own final guard must stop this one.
            case .settings, .cliLateService: processes.append(process(84, settings, regular: true))
            case .writer: processes.append(process(85, contents + "Resources/UnknownWriter"))
            default: break
            }
        }
        return processes
    }

    static func instances(of app: InstalledApp) -> [pid_t] {
        guard app.path.path == logicalPath else {
            return AppRestarter.runningInstances(of: app).map(\.processIdentifier)
        }
        return state.withLock { $0.running ? [getpid()] : [] }
    }

    static func launch(_ path: URL, activates: Bool) -> Bool {
        guard path.path == logicalPath, !activates,
              let build = info(of: path)[product.buildKey] as? String else { return false }
        return state.withLock {
            $0.events.append("open-" + build)
            $0.running = true
            return true
        }
    }
}

private struct ProbeApplication: Sendable {
    let processIdentifier: pid_t
    let bundleIdentifier: String?
    let bundleURL: URL
    let executableURL: URL?
    var isTerminated: Bool { ProbeOS.state.withLock { !$0.running } }

    init?(_ pid: pid_t, app: InstalledApp) {
        guard pid == getpid(), NSRunningApplication(processIdentifier: pid) != nil else { return nil }
        processIdentifier = pid
        bundleIdentifier = app.bundleID
        bundleURL = app.path
        executableURL = app.path.appendingPathComponent("Contents/MacOS/" + app.name)
    }

    func terminate() -> Bool {
        let scenario = ProbeOS.state.withLock {
            $0.events.append("quit")
            $0.running = false
            return $0.scenario
        }
        if scenario == .damagedAfterQuit { ProbeOS.damageSeal() }
        if scenario == .cancellation || scenario == .damagedAfterQuit {
            withUnsafeCurrentTask { $0?.cancel() }
        }
        return true
    }
}

extension InputMethodHandoff.Request {
    public static func checkRouteFixture(_ result: UpdateResult, _ scenario: InputMethodHandoff.ProbeCase,
        beforeInstall: @MainActor (URL) async throws -> Void = { _ in }) async throws -> Bool {
        let files = FileManager.default
        let product: ProbeOS.Product = switch result.app.bundleID {
        case ProbeOS.Product.weType.bundleID: .weType
        case ProbeOS.Product.qianwen.bundleID: .qianwen
        default: .doubao
        }
        let running = product != .qianwen && scenario != .stopped && scenario != .startedWhileStaged
        ProbeOS.state.withLock { $0 = .init(product: product, scenario: scenario, running: running) }
        guard result.app.bundleID == product.bundleID, result.app.path.path == ProbeOS.logicalPath,
              let oldZip = Bundle.main.url(forResource: product.oldZip, withExtension: "zip") else { return false }
        let root = ProbeOS.root
        let target = try ProbeOS.destination(result.app.path)
        // Never adopt an existing directory. A thrown assertion or an
        // early refusal must not leave this case's installation for the next.
        typealias Identity = InputMethodDataBackup.PreparedRestore.Identity
        guard mkdir(root.path, 0o700) == 0, let owned = try Identity.read(root) else { throw ProbeOS.Failure() }
        defer {
            if (try? Identity.read(root)) == owned { try? files.removeItem(at: root) }
        }
        let source = try await ArchiveExtractor.extractApp(from: oldZip, workDir: root)
        try files.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        try files.moveItem(at: source, to: target)
        guard let old = try SignatureVerifier.verifyCodeSignatureCapturingCdhash(appAt: target),
              try ProbeOS.team(at: target) == product.team else { return false }
        if scenario == .cliPin {
            guard product == .qianwen, InputMethodHandoff.request == nil,
                  let zip = Bundle.main.url(forResource: product.newZip, withExtension: "zip") else { return false }
            let work = root.appendingPathComponent("Candidate")
            try files.createDirectory(at: work, withIntermediateDirectories: false)
            let app = try await ArchiveExtractor.extractApp(from: zip, workDir: work)
            guard let hash = try SignatureVerifier.verifyCodeSignatureCapturingCdhash(appAt: app), hash != old
            else { return false }
            try InputMethodHandoff.checkPayload(ProbeOS.info(of: app), for: result)
            let wrong = InPlaceSwap.StagedCopyRequirement(text: "never", pinnedCdhash: old)
            for check in [nil, wrong] {
                do {
                    try await VendorInstaller().installApp(app, over: result, stagedCheck: check, refuseElevation: true)
                    return false
                } catch InPlaceSwap.SwapError.invalidTarget(let message) {
                    guard message.contains("input method download"),
                          try SignatureVerifier.verifyCodeSignatureCapturingCdhash(appAt: target) == old,
                          ProbeOS.info(of: target)[product.buildKey] as? String == product.oldBuild,
                          ProbeOS.state.withLock({ !$0.whileStaged && $0.events.isEmpty }) else { return false }
                }
            }
            return true
        }
        if scenario == .secondCopy {
            try files.createDirectory(at: ProbeOS.otherCopy.deletingLastPathComponent(), withIntermediateDirectories: true)
            try files.copyItem(at: target, to: ProbeOS.otherCopy)
        }
        let requestless = [.cli, .cliLateService, .cliWrongBuild, .cliVendorStage, .plannedQuit, .secondCopy, .unlinkedCopy].contains(scenario)
        let request = requestless ? nil : Self(for: result, observed: running ? [getpid()] : [], permits: { true })
        guard requestless || request?.mayQuit == running else { return false }
        try await beforeInstall(target)
        let coordinator = InstallCoordinator(runningProcesses: { ProbeOS.snapshot() },
                                             agentProcesses: { [] }, signalAgent: { _, _ in })
        let passed = try await Task { @MainActor in
            do {
                let outcome: InstallCoordinator.Outcome
                if scenario == .plannedQuit {
                    let quit = AutomaticInstall.QuitBeforeApply { throw ProbeOS.Failure() }
                    do {
                        _ = try await AutomaticInstall.$active.withValue(true) {
                            try await AutomaticInstall.$permission.withValue({ true }) {
                                try await AutomaticInstall.$quitBeforeApply.withValue(quit) {
                                    try await coordinator.perform(result, route: .vendor, installedPopulation: [result.app],
                                        digestOnlyAllowed: false, progress: ProbeOS.progress)
                                }
                            }
                        }
                        return false
                    } catch let error as AutomaticInstall.Deferred {
                        return quit.pending && error.reason == AppMustQuitBeforeUpdate(appName: result.app.name).localizedDescription
                    }
                }
                if requestless {
                    // Like DuoKit.Install, deliberately omit the request.
                    outcome = try await coordinator.perform(result, route: .vendor, installedPopulation: [result.app],
                        digestOnlyAllowed: false, progress: ProbeOS.progress)
                } else {
                    outcome = try await coordinator.perform(result, route: .vendor, installedPopulation: [result.app],
                        digestOnlyAllowed: false, inputMethodRequest: request, progress: ProbeOS.progress)
                }
                if scenario == .damagedAfterSwap {
                    return outcome.applied && outcome.appNotRestored == result.app.name
                }
                guard outcome.applied, outcome.appNotRestored == nil else { return false }
                return scenario == .running || scenario == .stopped || scenario == .cli
            } catch is CancellationError {
                return Task.isCancelled && (scenario == .cancellation || scenario == .damagedAfterQuit)
            } catch is AppMustQuitBeforeUpdate {
                return [.changedBeforeQuit, .relaunched, .startedWhileStaged, .settings, .writer,
                        .cliLateService, .secondCopy, .unlinkedCopy].contains(scenario)
            } catch VendorInstaller.InstallError.packageVersionMismatch(let expected, let downloaded) {
                return scenario == .cliWrongBuild && expected == VersionSide(marketing: "1.3.10", build: "1.3.10.77")
                    && downloaded == VersionSide(marketing: "1.3.10", build: "1.3.10.76")
            } catch InPlaceSwap.SwapError.notReplaceable(let message) {
                return scenario == .cliVendorStage && message.contains("Contents_update")
            } catch SignatureVerifier.VerifyError.codeSignatureInvalid {
                return scenario == .damagedBeforeQuit
            }
        }.value
        let observed = ProbeOS.state.withLock { $0 }
        if scenario == .cliVendorStage {
            guard try Data(contentsOf: ProbeOS.vendorStage.appendingPathComponent("payload")) == Data("vendor".utf8)
            else { return false }
            try files.removeItem(at: ProbeOS.vendorStage)
        }
        let disk = try? SignatureVerifier.verifyCodeSignatureCapturingCdhash(appAt: target)
        let build = ProbeOS.info(of: target)[product.buildKey] as? String
        let damagedAtRecovery = scenario == .damagedAfterQuit || scenario == .damagedAfterSwap
        guard passed, observed.sawMain == running, (request?.needsManualRecovery ?? false) == damagedAtRecovery
        else { return false }
        let applied = [.running, .stopped, .cli, .damagedAfterSwap].contains(scenario)
        guard build == (applied ? product.newBuild : product.oldBuild) else { return false }
        if damagedAtRecovery || scenario == .damagedBeforeQuit {
            guard observed.damaged, disk == nil else { return false }
        } else {
            guard let disk, (disk != old) == applied else { return false }
        }
        switch scenario {
        case .running:
            let expected = ["verify", "quit", "verify"] + (product == .doubao ? ["open-" + product.newBuild] : [])
            return observed.beforeStaging && observed.whileStaged && observed.events == expected
        case .cancellation:
            return observed.events == ["verify", "quit", "verify", "open-" + product.oldBuild]
        case .plannedQuit:
            return !observed.fetched && !observed.applying && !observed.whileStaged && observed.events.isEmpty
        case .cliPin: return false // handled before the coordinator
        case .cliWrongBuild:
            return observed.fetched && !observed.whileStaged && observed.events.isEmpty
        case .stopped, .startedWhileStaged, .cli, .cliLateService, .secondCopy, .unlinkedCopy, .cliVendorStage:
            return observed.whileStaged && observed.events.isEmpty
        case .changedBeforeQuit, .damagedBeforeQuit:
            return observed.events == ["verify"]
        case .damagedAfterQuit, .damagedAfterSwap:
            return observed.events == ["verify", "quit", "verify"]
        case .relaunched, .settings, .writer:
            if product == .qianwen { return observed.whileStaged && observed.events.isEmpty }
            return observed.beforeStaging && observed.whileStaged && observed.events == ["verify", "quit", "verify", "open-" + product.oldBuild]
        }
    }
}

extension InputMethodHandoff {
    public static func checkQianwenBuild(_ result: UpdateResult, sameVersion: UpdateResult, refused: [UpdateResult]) throws -> Bool {
        let team = "8T9NQJXDU3"
        var info = ["CFBundleIdentifier": "com.qianwen.inputmethod.desktopime", "CFBundleExecutable": "QianwenIME",
                    "CFBundleShortVersionString": "1.2.26", "CFBundleVersion": "1.2.26.41",
                    "QianwenSubVersion": "release", "QianwenUpdateChannel": "stable"]
        guard matchesInstalledCopy(result.app, info: info, team: team),
              !matchesInstalledCopy(result.app, info: info, team: "OTHER") else { return false }
        info["CFBundleVersion"] = "1.3.10.76"
        info["CFBundleShortVersionString"] = "1.3.10"
        guard !matchesInstalledCopy(result.app, info: info, team: team) else { return false }
        try checkPayload(info, for: result)
        try checkPayload(info, for: sameVersion)
        for offer in refused {
            do { try checkPayload(info, for: offer); return false }
            catch VendorInstaller.InstallError.packageVersionMismatch(let expected, let downloaded) {
                guard expected == downloaded else { return false }
            }
        }
        for (key, value) in ["CFBundleVersion": "1.3.10.77", "CFBundleShortVersionString": "1.2.26",
                             "CFBundleExecutable": "QianwenIMEUpdater", "QianwenSubVersion": "debug",
                             "QianwenUpdateChannel": "beta", "CFBundleIdentifier": "com.qianwen.inputmethod.desktopime.installer"] {
            var changed = info
            changed[key] = value
            do {
                try checkPayload(changed, for: result)
                return false
            } catch VendorInstaller.InstallError.packageVersionMismatch { }
        }
        return true
    }
}
