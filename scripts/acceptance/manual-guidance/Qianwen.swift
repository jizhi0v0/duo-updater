import AppKit
import DuoUpdaterCore

@MainActor
struct QianwenProbe {
    let location = "/Library/Input Methods/QianwenIME.app"

    func offer(_ path: String? = nil, build: String = "1.2.26.41", offered: String = "1.3.10.76") -> UpdateResult {
        let app = InstalledApp(name: "QianwenIME", bundleID: "com.qianwen.inputmethod.desktopime",
                               shortVersion: build == "1.2.26.41" ? "1.2.26" : "1.3.10", buildVersion: build,
                               path: URL(fileURLWithPath: path ?? location), isMASApp: false, sparkleFeedURL: nil)
        let remote = RemoteVersion(shortVersion: "1.3.10", version: offered,
                                   downloadURL: URL(string: "https://example.invalid/QianwenInstaller.dmg"),
                                   sourceName: "Vendor", vendorInstallerKind: .dmg,
                                   nestedArchivePath: "Contents/Resources/QianwenIME.zip")
        return UpdateResult(app: app, remote: remote, status: UpdateChecker.evaluate(installed: app, remote: remote))
    }

    func checkRows(_ model: AppListModel) throws {
        for path in [location, NSHomeDirectory() + location, "/Library/Input Methods/Renamed.app", location] {
            let result = offer(path)
            let eligible = path == location
            let route: UpdateRoute = eligible ? .autoInstall : .detectionOnly
            model.supplyGuidanceResult(result, digest: false)
            try require(result.hasUpdate && model.canAutoInstall(result) == eligible
                        && model.rowState(for: result) == .updateAvailable(route)
                        && InputMethodHandoff.supports(result) == eligible,
                        "Unexpected Qianwen installation location")
        }
        try require(offer(build: "1.3.10.75").hasUpdate && !offer(build: "1.3.10.76").hasUpdate
                    && !offer(build: "1.3.10.77").hasUpdate, "Qianwen lost the fourth build component")
    }

    func checkCLI(_ prefs: Preferences, domain: String) async throws {
        let previous = prefs.keepBackups
        defer { prefs.keepBackups = previous }
        prefs.keepBackups = true
        let failures: [InstallCoordinator.BackupOutcome] = [
            .failed, .unreadable(path: "unreadable"), .savedWithoutUserData(missing: 1), .insufficientSpace,
        ]
        for outcome in failures {
            try await ProtectionCLI.checkCLI(offer(), domain: domain, backup: outcome, expectBackup: true, proceed: false)
        }
        try await ProtectionCLI.checkCLI(offer(), domain: domain, backup: .saved, expectBackup: true, proceed: true)
        prefs.keepBackups = false
        try await ProtectionCLI.checkCLI(offer(), domain: domain, backup: .failed, expectBackup: false, proceed: true)
    }

    func checkPlannedQuit(_ prefs: Preferences) async throws {
        let previous = prefs.automaticUpdates
        let frequency = prefs.checkFrequency
        defer { prefs.automaticUpdates = previous; prefs.checkFrequency = frequency }
        prefs.automaticUpdates = true
        prefs.checkFrequency = .every6Hours
        let result = offer()
        let quit = AutomaticInstall.QuitBeforeApply { throw Failure("Unexpected planned quit") }
        let count = NestedProbe.handoffs.count
        defer { NestedProbe.handoffs.removeLast(NestedProbe.handoffs.count - count) }
        try await AutomaticInstall.$active.withValue(true) {
            try await AutomaticInstall.$permission.withValue({ true }) {
                let refused = await AutomaticInstall.$quitBeforeApply.withValue(quit) {
                    await AppListModel(prefs: prefs).plannedInstallFixture(result)
                }
                guard case .deferred(let reason) = refused, reason == "Quit QianwenIME, then update again.",
                      quit.pending, NestedProbe.handoffs.count == count else {
                    throw Failure("Planned quit did not defer before backup: " + String(describing: refused))
                }
                _ = await AppListModel(prefs: prefs).plannedInstallFixture(result)
                try require(NestedProbe.handoffs.count == count + 1 && NestedProbe.handoffs.last?.id == result.id,
                            "A stopped copy did not reach the backup boundary")
            }
        }
    }

    func checkProcesses(_ model: AppListModel) throws {
        let result = offer()
        model.supplyGuidanceResult(result, digest: false, running: true)
        let quit = AutomaticInstall.QuitBeforeApply { throw Failure("Unexpected automatic quit") }
        let refused = AutomaticInstall.$active.withValue(true) {
            AutomaticInstall.$quitBeforeApply.withValue(quit) {
                InstallCoordinator.processRefusal(for: result, route: .vendor, processes: { [] })
            }
        }
        try require(refused is AppMustQuitBeforeUpdate && quit.pending, "Qianwen accepted a planned automatic quit")
        let previous = model.prefs.autoRestartAfterUpdate
        defer { model.prefs.autoRestartAfterUpdate = previous }
        for enabled in [false, true] {
            model.prefs.autoRestartAfterUpdate = enabled
            guard let request = model.prepareHandoffFixture(result, observed: [getpid()]) else {
                throw Failure("Missing Qianwen request")
            }
            try require(!InputMethodHandoff.hasQuitAuthority(request), "Unexpected Qianwen quit permission")
            func process(_ suffix: String, pid: pid_t, user: uid_t = geteuid()) -> NestedAppGuard.RunningProcess {
                .init(pid: pid, parentPID: 1, executablePath: location + "/Contents/" + suffix,
                      isRegularApp: true, startedAt: Date(), userID: user)
            }
            for blocker in [process("MacOS/QianwenIME", pid: 61),
                            process("Helpers/QianwenIMEService.app/Contents/MacOS/QianwenIMEService", pid: 62),
                            process("Helpers/QianwenIMEUpdater", pid: 63),
                            process("MacOS/QianwenIME", pid: 64, user: geteuid() + 1)] {
                for plan in [nil, request] {
                    try require(InstallCoordinator.processRefusal(for: result, route: .vendor,
                        inputMethodRequest: plan, processes: { [blocker] }) is AppMustQuitBeforeUpdate,
                        "Qianwen allowed a running writer")
                }
            }
        }
    }
}
