import AppKit
import DuoUpdaterCore

@MainActor
struct InputMethodProbe {
    let location = "/Library/Input Methods/DoubaoIme.app"

    func offer(_ path: String? = nil) -> UpdateResult {
        let app = InstalledApp(name: "DoubaoIme", bundleID: "com.bytedance.inputmethod.doubaoime",
                               shortVersion: "1.0.2", buildVersion: "1000207",
                               path: URL(fileURLWithPath: path ?? location), isMASApp: false, sparkleFeedURL: nil)
        let remote = RemoteVersion(shortVersion: "1.2.1", version: "1020102",
                                   downloadURL: URL(string: "https://example.invalid/installer.zip"),
                                   sourceName: "Vendor", vendorInstallerKind: .zip,
                                   nestedArchivePath: "Contents/Resources/DoubaoIme.zip")
        return UpdateResult(app: app, remote: remote, status: UpdateChecker.evaluate(installed: app, remote: remote))
    }

    func checkRows(_ model: AppListModel) throws {
        let user = offer(NSHomeDirectory() + location)
        for (result, eligible) in [(offer(), true), (user, false), (offer(), true)] {
            model.supplyGuidanceResult(result, digest: false)
            let route: UpdateRoute = eligible ? .autoInstall : .detectionOnly
            try require(result.hasUpdate && model.canAutoInstall(result) == eligible
                        && model.rowState(for: result) == .updateAvailable(route)
                        && InputMethodHandoff.supports(result) == eligible, "Wrong location or stale install action")
        }
    }

    private func process(_ suffix: String, pid: pid_t, user: uid_t = geteuid()) -> NestedAppGuard.RunningProcess {
        .init(pid: pid, parentPID: 1, executablePath: location + "/Contents/" + suffix,
              isRegularApp: false, startedAt: Date(), userID: user)
    }

    func checkAuthority(_ model: AppListModel) throws {
        let result = offer()
        // Never send a quit. Use this process as an observable running instance,
        // so accidentally granting permission on opt-out cannot pass by chance.
        let current = getpid()
        let main = process("MacOS/DoubaoIme", pid: current)
        model.supplyGuidanceResult(result, digest: false, running: true)
        let previous = model.prefs.autoRestartAfterUpdate
        defer { model.prefs.autoRestartAfterUpdate = previous }
        model.prefs.autoRestartAfterUpdate = false
        let optOut = model.prepareHandoffFixture(result, observed: [current])
        model.prefs.autoRestartAfterUpdate = true
        guard let allowed = model.prepareHandoffFixture(result, observed: [current]),
              let denied = optOut,
              let stopped = model.prepareHandoffFixture(result, observed: [])
        else { throw Failure("Missing interactive handoff guard") }
        try require(InputMethodHandoff.hasQuitAuthority(allowed), "Missing authorized running fixture")
        for request in [denied, stopped] {
            try require(!InputMethodHandoff.hasQuitAuthority(request)
                        && InstallCoordinator.processRefusal(for: result, route: .vendor,
                            inputMethodRequest: request, processes: { [main] }) is AppMustQuitBeforeUpdate,
                        "A newly opened or unauthorized process reached backup")
        }
        let automatic = AutomaticInstall.$active.withValue(true) {
            model.prepareHandoffFixture(result, observed: [current])
        }
        try require(automatic == nil, "Manual handoff took ownership of automatic quit")
    }

    func checkExchange() throws {
        let result = offer()
        let main = process("MacOS/DoubaoIme", pid: 21)
        let reporter = "Frameworks/Parfait.framework/Versions/A/Resources/parfait_crash_handler"
        let retained = process(reporter, pid: 22)
        let settings = process("Applications/DoubaoImeSettings.app/Contents/MacOS/DoubaoImeSettings", pid: 23)
        try require(InputMethodHandoff.mainProcess(for: result, processes: [main, retained]) == main,
                    "Main was not distinguished from the crash handler")
        try require(InputMethodHandoff.permitsExchange(result.app, [retained]), "Vendor reporter blocked exchange")
        let relaunched = process("MacOS/DoubaoIme", pid: 24)
        let settingsReporter = process("Applications/DoubaoImeSettings.app/Contents/" + reporter, pid: 27)
        for blocker in [settings, settingsReporter, relaunched, process(reporter, pid: 25, user: geteuid() + 1),
                        process("Resources/UnknownWriter", pid: 26)] {
            try require(!InputMethodHandoff.permitsExchange(result.app, [retained, blocker]),
                        "Exchange accepted an independent writer, another user or a restarted main")
        }
        try require(InputMethodHandoff.refusal(for: result, processes: [settings, main],
                                               beforeExchange: false) is AppMustQuitBeforeUpdate,
                    "Settings did not prevent the main quit")
    }

    func checkBackup(_ prefs: Preferences, offer result: UpdateResult, interruptedCanProceed: Bool,
                     expected: String = "Update stopped because the input method could not be fully backed up.") async throws {
        guard let request = InputMethodHandoff.Request(for: result, observed: [], permits: { false })
        else { throw Failure("Missing backup request") }
        let root = DuoStateDirectory.base.appendingPathComponent("DuoUpdater/Backups")
        try require(BackupStore.outboxRoot.path == root.path
                    && BackupStore.rollbackPointsRoot.deletingLastPathComponent().path == root.path
                    && BackupStore.pendingBackupsRoot.deletingLastPathComponent().path == root.path,
                    "Backup settlement outside the isolated state directory")
        let outcomes: [(InstallCoordinator.BackupOutcome, Bool)] = [
            (.saved, true), (.savedWithoutRuntimeState(omitted: 1), true),
            (.skippedForEarlierInstall(.interrupted), interruptedCanProceed),
            (.savedWithoutUserData(missing: 1), false),
            (.failed, false), (.insufficientSpace, false),
        ]
        for (backup, proceed) in outcomes {
            let model = AppListModel(prefs: prefs)
            var warning: String?
            var entered = false
            var continued = false
            let attempt = try await model.prepareProtectionFixture(
                result, once: true, imeFixture: (request, backup),
                beforeBackup: { entered = true }, afterBackup: { warning = $0 },
                inspect: { _ in continued = true })
            try require(entered && continued == proceed && attempt == (proceed ? .installed : .notInstalled),
                        "Unexpected outcome for input method backup")
            if !proceed {
                try require(warning?.isEmpty == false, "No backup warning was produced before refusal")
                try require(model.installErrors[result.id] == expected
                            && model.installNotes[result.id] == nil,
                            "The row failed to explain why installation stopped")
            }
        }
    }
}
