import Foundation
import Synchronization

// Compiled in the exported Core. Drive the real coordinator and nested
// installer with a GUI request or with the CLI's requestless call.
public enum QianwenAcceptance {
    private enum Scenario: Sendable {
        case stopped, startedWhileStaged, settings, writer
        case cli, cliLateService, cliPin, cliWrongBuild, cliVendorStage, secondCopy, unlinkedCopy
    }

    private struct State: Sendable {
        let scenario: Scenario
        var fetchedExtension: String?
        var whileStaged = false
        var attemptedProcessAction = false
    }

    private struct Failure: Error { let scenario: Scenario }
    private static let state = Mutex(State(scenario: .stopped))
    private static let root = DuoStateDirectory.base.appending(path: "IME")
    static let target = root.appending(path: "Library/Input Methods/QianwenIME.app")
    private static let otherCopy = root.appending(path: "User/Library/Input Methods/Renamed.app")
    private static let vendorStage = target.appending(path: "Contents_update")
    private static let id = "com.qianwen.inputmethod.desktopime"
    private static let oldBuild = "1.2.26.41"
    private static let newBuild = "1.3.10.76"

    // Project only the probe identity onto the fields used by the policy.
    // The installer still checks real signatures and pins the actual CDHash.
    static func info(of url: URL) -> [String: Any] {
        var values = SignatureVerifier.infoPlist(of: url)
        if values["CFBundleIdentifier"] as? String == "com.duoupdater.acceptance.ime-fixture" {
            values["CFBundleIdentifier"] = id
        }
        return values
    }

    static func team(at url: URL) throws -> String? {
        if BaiduLab.active { return try SignatureVerifier.teamIdentifier(at: url) }
        guard let signer = try SignatureVerifier.teamIdentifier(at: url),
              signer == (try SignatureVerifier.teamIdentifier(at: Bundle.main.bundleURL)) else { return nil }
        return "8T9NQJXDU3"
    }

    static func download(_ url: URL) throws -> DownloadedUpdate {
        let scenario = state.withLock { $0.scenario }
        // Mount the vendor-shaped image once for the stopped update. All
        // other races still unpack and verify the same nested signed installer.
        let ext = scenario == .stopped ? "dmg" : "zip"
        guard url.host == "example.invalid",
              let archive = Bundle.main.url(forResource: "QianwenInstaller", withExtension: ext)
        else { throw Failure(scenario: scenario) }
        let work = root.appending(path: "Download")
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: false)
        let copy = work.appending(path: "Installer." + ext)
        try FileManager.default.copyItem(at: archive, to: copy)
        state.withLock { $0.fetchedExtension = copy.pathExtension }
        return DownloadedUpdate(archiveURL: copy, bytesDownloaded: 0, workDir: work)
    }

    // No stopped update should reach the signature reads that prepare
    // the running copy for termination or recovery.
    static func transitionSignatureRead(_ url: URL) -> URL {
        if url.path == target.path { state.withLock { $0.attemptedProcessAction = true } }
        return url
    }

    static func refuseProcessAction() -> Bool {
        if BaiduLab.active { BaiduWriter.processAction() }
        state.withLock { $0.attemptedProcessAction = true }
        return false
    }

    static func instances() -> [pid_t] {
        if BaiduLab.active { BaiduWriter.processAction() }
        state.withLock { $0.attemptedProcessAction = true }
        return []
    }

    static func snapshot() -> [NestedAppGuard.RunningProcess] {
        if BaiduLab.active { return BaiduLab.snapshot() }
        func process(_ pid: pid_t, _ path: String, regular: Bool = false) -> NestedAppGuard.RunningProcess {
            .init(pid: pid, parentPID: 1, executablePath: path, isRegularApp: regular,
                  startedAt: Date(), userID: geteuid())
        }
        var processes = [process(1, "/sbin/launchd")]
        let staged = target.appending(path: InPlaceSwap.rotationStagedName)
        guard FileManager.default.fileExists(atPath: staged.path) else { return processes }
        let scenario = state.withLock { $0.whileStaged = true; return $0.scenario }
        let service = "/Contents/Helpers/QianwenIMEService.app/Contents/MacOS/QianwenIMEService"
        switch scenario {
        case .cliVendorStage:
            // The assertion below requires this marker to survive the refusal.
            try? FileManager.default.createDirectory(at: vendorStage, withIntermediateDirectories: false)
            try? Data("vendor".utf8).write(to: vendorStage.appending(path: "payload"), options: .withoutOverwriting)
        case .secondCopy:
            processes.append(process(88, otherCopy.path + service, regular: true))
        case .unlinkedCopy:
            processes.append(.init(pid: 89, parentPID: 1, executablePath: nil, launchedPath: otherCopy.path + service,
                                   isRegularApp: false, startedAt: Date(), userID: geteuid()))
        case .startedWhileStaged:
            processes.append(process(83, target.path + "/Contents/MacOS/QianwenIME"))
        case .settings, .cliLateService:
            processes.append(process(84, target.path + service, regular: true))
        case .writer:
            processes.append(process(85, target.path + "/Contents/Resources/UnknownWriter"))
        default: break
        }
        return processes
    }

    private static func checkPin(_ result: UpdateResult, old: String) async throws -> Bool {
        guard InputMethodHandoff.request == nil,
              let zip = Bundle.main.url(forResource: "QianwenIME", withExtension: "zip") else { return false }
        let work = root.appending(path: "Candidate")
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: false)
        let app = try await ArchiveExtractor.extractApp(from: zip, workDir: work)
        guard let hash = try SignatureVerifier.verifyCodeSignatureCapturingCdhash(appAt: app), hash != old
        else { return false }
        try InputMethodHandoff.checkPayload(info(of: app), for: result)
        let wrong = InPlaceSwap.StagedCopyRequirement(text: "never", pinnedCdhash: old)
        for check in [nil, wrong] {
            do {
                try await VendorInstaller().installApp(app, over: result, stagedCheck: check, refuseElevation: true)
                return false
            } catch InPlaceSwap.SwapError.invalidTarget(let message) {
                guard message.contains("input method download"),
                      try SignatureVerifier.verifyCodeSignatureCapturingCdhash(appAt: target) == old,
                      info(of: target)["CFBundleVersion"] as? String == oldBuild,
                      state.withLock({ !$0.whileStaged }),
                      !FileManager.default.fileExists(atPath: target.appending(path: InPlaceSwap.rotationStagedName).path)
                else { return false }
            }
        }
        return true
    }

    @MainActor private static func exercise(_ scenario: Scenario) async throws -> Bool {
        state.withLock { $0 = State(scenario: scenario) }
        let files = FileManager.default
        guard let archive = Bundle.main.url(forResource: "QianwenOld", withExtension: "zip") else { return false }
        let source = try await ArchiveExtractor.extractApp(from: archive, workDir: root)
        try files.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        try files.moveItem(at: source, to: target)
        guard let old = try SignatureVerifier.verifyCodeSignatureCapturingCdhash(appAt: target),
              try team(at: target) == "8T9NQJXDU3" else { return false }
        let app = InstalledApp(name: "QianwenIME", bundleID: id, shortVersion: "1.2.26", buildVersion: oldBuild,
                               path: target, isMASApp: false, sparkleFeedURL: nil)
        let remote = RemoteVersion(shortVersion: "1.3.10", version: scenario == .cliWrongBuild ? "1.3.10.77" : newBuild,
                                   downloadURL: URL(string: "https://example.invalid/QianwenInstaller.dmg"),
                                   sourceName: "Vendor", vendorInstallerKind: .dmg,
                                   nestedArchivePath: "Contents/Resources/QianwenIME.zip")
        let result = UpdateResult(app: app, remote: remote, status: UpdateChecker.evaluate(installed: app, remote: remote))
        if scenario == .cliPin { return try await checkPin(result, old: old) }
        if scenario == .secondCopy {
            try files.createDirectory(at: otherCopy.deletingLastPathComponent(), withIntermediateDirectories: true)
            try files.copyItem(at: target, to: otherCopy)
        }
        let interactive = [.stopped, .startedWhileStaged, .settings, .writer].contains(scenario)
        let request = interactive ? InputMethodHandoff.Request(for: result, observed: [], permits: { true }) : nil
        guard !interactive || request?.mayQuit == false else { return false }
        let coordinator = InstallCoordinator(runningProcesses: snapshot, agentProcesses: { [] }, signalAgent: { _, _ in _ = refuseProcessAction() })
        let applied = scenario == .stopped || scenario == .cli
        do {
            let outcome: InstallCoordinator.Outcome
            if let request {
                outcome = try await coordinator.perform(result, route: .vendor, installedPopulation: [app],
                    digestOnlyAllowed: false, inputMethodRequest: request, progress: { _ in })
            } else {
                outcome = try await coordinator.perform(result, route: .vendor, installedPopulation: [app],
                    digestOnlyAllowed: false, progress: { _ in })
            }
            guard applied, outcome.applied, outcome.appNotRestored == nil else { return false }
        } catch is AppMustQuitBeforeUpdate {
            guard [.startedWhileStaged, .settings, .writer, .cliLateService, .secondCopy, .unlinkedCopy].contains(scenario)
            else { return false }
        } catch VendorInstaller.InstallError.packageVersionMismatch(let expected, let downloaded) {
            guard scenario == .cliWrongBuild, expected == VersionSide(marketing: "1.3.10", build: "1.3.10.77"),
                  downloaded == VersionSide(marketing: "1.3.10", build: newBuild) else { return false }
        } catch InPlaceSwap.SwapError.notReplaceable(let message) {
            guard scenario == .cliVendorStage, message.contains("Contents_update"),
                  try Data(contentsOf: vendorStage.appending(path: "payload")) == Data("vendor".utf8) else { return false }
            try files.removeItem(at: vendorStage)
        }
        let observed = state.withLock { $0 }
        guard observed.fetchedExtension == (scenario == .stopped ? "dmg" : "zip"),
              observed.whileStaged == (scenario != .cliWrongBuild), request?.needsManualRecovery != true,
              let disk = try SignatureVerifier.verifyCodeSignatureCapturingCdhash(appAt: target),
              (disk != old) == applied else { return false }
        return info(of: target)["CFBundleVersion"] as? String == (applied ? newBuild : oldBuild)
    }

    @MainActor public static func run() async throws {
        func check(_ name: String, _ scenarios: [Scenario]) async throws {
            for scenario in scenarios {
                try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
                guard try await exercise(scenario), state.withLock({ !$0.attemptedProcessAction })
                else { throw Failure(scenario: scenario) }
                try FileManager.default.removeItem(at: root)
            }
            print("CASE \(name)")
        }
        try await check("qianwen-cli-rejections", [.cliLateService, .cliVendorStage, .secondCopy, .unlinkedCopy, .cliWrongBuild])
        try await check("qianwen-cli-pin", [.cliPin])
        // Keep a real mount without waiting on diskutil's machine-wide
        // StorageKit sync. InstallChildProcessTests covers both tools.
        try await DiskImageMount.$toolOverride.withValue(.hdiutil) {
            try await check("qianwen-nested-dmg", [.stopped, .cli, .startedWhileStaged, .settings, .writer])
        }
    }
}

public enum BaiduProfileAcceptance {
    private enum Failure: Error { case snapshot, profile, exchange, refused }

    public static func run() async throws {
        for commit in [true, false] {
            let files = FileManager.default
            let home = DuoStateDirectory.base.appending(path: "BaiduProfile-" + UUID().uuidString)
            try files.createDirectory(at: home, withIntermediateDirectories: false)
            defer { try? files.removeItem(at: home) }
            try await InputMethodDataBackup.$homeOverride.withValue(home) {
                try await exercise(in: home, commit: commit)
            }
            print(commit ? "CASE baidu-profile-restore" : "CASE baidu-profile-failure")
        }
    }

    private static func exercise(in home: URL, commit: Bool) async throws {
        let files = FileManager.default
        let id = BaiduLab.id
        let app = home.appending(path: "Library/Input Methods/BaiduIM.app")
        let live = app.appending(path: "Contents")
        let stage = home.appending(path: "Staged/BaiduIM.app/Contents")
        let generation = home.appending(path: "Backup")
        let words = home.appending(path: "Library/Application Support/BaiduInput/words")
        let prefs = home.appending(path: "Library/Preferences/\(id).plist")
        let unrelated = [home.appending(path: "Library/Application Support/BaiduIM/words"),
                         home.appending(path: "Library/Preferences/\(id).installer.plist")]
        for folder in [live, stage, generation] {
            try files.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        let saved = Data("saved".utf8)
        let current = Data("current".utf8)
        try current.write(to: live.appending(path: "build"))
        try saved.write(to: stage.appending(path: "build"))
        for url in [words, prefs] + unrelated {
            try files.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try saved.write(to: url)
        }
        guard await InputMethodDataBackup.stageCompleteSnapshot(
            bundleName: "BaiduIM", bundleID: id, key: "BaiduIM", in: generation)
        else { throw Failure.snapshot }
        let snapshot = generation.appending(path: "UserData")
        guard try Set(files.contentsOfDirectory(atPath: snapshot.path)) ==
                ["Application_Support-BaiduInput", "Preferences-\(id).plist", "userdata.json"]
        else { throw Failure.snapshot }
        for url in [words, prefs] + unrelated { try current.write(to: url) }
        let plan = try await InputMethodDataBackup.prepareRestore(
            from: snapshot, in: home, method: .baidu, bundleID: id)
        func verify(_ profile: Data, build: Data) throws {
            guard try Data(contentsOf: words) == profile, try Data(contentsOf: prefs) == profile,
                  try Data(contentsOf: live.appending(path: "build")) == build,
                  try unrelated.allSatisfy({ try Data(contentsOf: $0) == current })
            else { throw Failure.profile }
        }
        try verify(current, build: current)
        do {
            // Inject the refusal after both profile locations have moved.
            try plan.exchange(over: app, stagedContents: stage, check: {
                try verify(saved, build: current)
            }, finish: {
                guard commit else { throw Failure.refused }
                guard renamex_np(stage.deletingLastPathComponent().path, app.path, UInt32(RENAME_SWAP)) == 0 else { throw Failure.exchange }
            })
            guard commit else { throw Failure.exchange }
        } catch Failure.refused where !commit {}
        let expected = commit ? saved : current
        try verify(expected, build: expected)
        guard InputMethodDataBackup.pendingRestoreRefusal(.baidu) == nil,
              try Data(contentsOf: snapshot.appending(path: "Application_Support-BaiduInput/words")) == saved,
              try Data(contentsOf: snapshot.appending(path: "Preferences-\(id).plist")) == saved
        else { throw Failure.snapshot }
    }
}
