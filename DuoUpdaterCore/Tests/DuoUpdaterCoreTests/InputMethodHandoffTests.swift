import Darwin
import Foundation
import Testing
@testable import DuoUpdaterCore

@Suite struct InputMethodHandoffTests {
    private let root = "/Library/Input Methods/DoubaoIme.app"
    private let main = "/Contents/MacOS/DoubaoIme"
    private let reporter = "/Contents/Frameworks/Parfait.framework/Versions/A/Resources/parfait_crash_handler"

    private func update(path: String? = nil, id: String = AppScanner.doubaoImeBundleID,
                        installed: String = "1000207", source: String = "Vendor",
                        archive: String? = "Contents/Resources/DoubaoIme.zip") -> UpdateResult {
        UpdateResult(
            app: InstalledApp(name: "DoubaoIme", bundleID: id, shortVersion: "1.0.2", buildVersion: installed,
                              path: URL(fileURLWithPath: path ?? root), isMASApp: false, sparkleFeedURL: nil),
            remote: RemoteVersion(shortVersion: "1.2.1", version: "1020102",
                                  downloadURL: URL(string: "https://example.invalid/DoubaoIme.zip"),
                                  sourceName: source, vendorInstallerKind: .zip, nestedArchivePath: archive),
            status: .updateAvailable(latest: "1.2.1"))
    }

    private func process(_ suffix: String, pid: pid_t = 42, user: uid_t? = geteuid(),
                         startedAt: Date? = Date()) -> NestedAppGuard.RunningProcess {
        .init(pid: pid, parentPID: 1, executablePath: root + suffix,
              isRegularApp: false, startedAt: startedAt, userID: user)
    }

    @Test func onlyTheVendorOfferForTheStandardInputMethodIsEligible() {
        #expect(InputMethodHandoff.supports(update()))
        let userCopy = update(path: NSHomeDirectory() + root)
        let settings = UpdateSettings(appStoreUpdateStrategy: .full, vendorInstallPolicy: .deferWhenRunning)
        let env = InstallEnvironment(isHelperEnabled: false, runningAppPaths: [], stagedSelfUpdates: [:])
        #expect(userCopy.hasUpdate)
        #expect(!UpdatePolicy.canAutoInstall(userCopy, settings: settings, environment: env))
        #expect(UpdatePolicy.canAutoInstall(update(), settings: settings, environment: env))
        #expect(!InputMethodHandoff.supports(userCopy))
        #expect(OneClickGateRegistry.withholding(userCopy.app, offering: userCopy.remote) != nil)
        #expect(OneClickGateRegistry.withholding(update().app, offering: update().remote) == nil)
        #expect(!InputMethodHandoff.supports(update(path: "/Applications/DoubaoIme.app")))
        #expect(!InputMethodHandoff.supports(update(path: root + ".copy.app")))
        #expect(!InputMethodHandoff.supports(update(id: "org.example.inputmethod")))
        #expect(!InputMethodHandoff.supports(update(source: "Homebrew")))
        #expect(!InputMethodHandoff.supports(update(archive: nil)))
    }

    @Test func doubaoIsReopenedAfterEitherSwapOutcome() {
        #expect(!InputMethodHandoff.startsOnDemand(update().app, applied: true))
        #expect(!InputMethodHandoff.startsOnDemand(update().app, applied: false))
    }

    @Test func installedIdentityAndWaveBuildAreRechecked() {
        let app = update().app
        let info: [String: Any] = ["CFBundleIdentifier": "com.bytedance.inputmethod.doubaoime", "CFBundleExecutable": "DoubaoIme",
                                   "CFBundleVersion": "1", "Wave Build Version Number": 1000207]
        let team = "96L78H6LMH"
        #expect(InputMethodHandoff.matchesInstalledCopy(app, info: info, team: team))
        #expect(!InputMethodHandoff.matchesInstalledCopy(app, info: info, team: nil))
        #expect(!InputMethodHandoff.matchesInstalledCopy(app, info: info, team: "OTHER"))
        for (key, value) in ["CFBundleExecutable": "Other", "CFBundleIdentifier": "org.example",
                             "CHANNEL_NAME": "beta", "Wave Build Version Number": "1020102"] {
            var changed = info
            changed[key] = value
            #expect(!InputMethodHandoff.matchesInstalledCopy(app, info: changed, team: team))
        }
    }

    @Test func payloadMustMatchBothVendorFieldsAndAdvanceTheInstalledBuild() throws {
        var info: [String: Any] = ["CFBundleIdentifier": AppScanner.doubaoImeBundleID,
                                   "CFBundleExecutable": "DoubaoIme", "CHANNEL_NAME": "release",
                                   "CFBundleShortVersionString": "1.2.1", "CFBundleVersion": "1",
                                   "Wave Build Version Number": "1020102"]
        try InputMethodHandoff.checkPayload(info, for: update())
        for installed in ["1020102", "1020103"] {
            #expect(throws: VendorInstaller.InstallError.self) {
                try InputMethodHandoff.checkPayload(info, for: update(installed: installed))
            }
        }
        info["CFBundleShortVersionString"] = "1.2.0"
        #expect(throws: VendorInstaller.InstallError.self) {
            try InputMethodHandoff.checkPayload(info, for: update())
        }
        info["CFBundleShortVersionString"] = "1.2.1"
        info["Wave Build Version Number"] = "1020101"
        #expect(throws: VendorInstaller.InstallError.self) {
            try InputMethodHandoff.checkPayload(info, for: update())
        }
        info["Wave Build Version Number"] = nil
        #expect(throws: VendorInstaller.InstallError.self) {
            try InputMethodHandoff.checkPayload(info, for: update())
        }
    }

    @Test func aMainRelaunchBlocksExchangeButItsOwnCrashReporterDoesNot() {
        let result = update()
        let running = process(main)
        let crash = process(reporter, pid: 45)
        let other = process(".copy.app" + main, pid: 46)
        #expect(InputMethodHandoff.mainProcess(for: result, processes: [other, running, crash]) == running)
        #expect(InputMethodHandoff.processRefusal(for: result.app, processes: [crash, other], beforeExchange: true) == nil)
        #expect(InputMethodHandoff.processRefusal(for: result.app, processes: [crash, running], beforeExchange: true)
                is AppMustQuitBeforeUpdate)
    }

    @MainActor @Test func stoppedOrUnauthorizedCopiesCannotQuitANewProcess() async throws {
        let result = update()
        let running = process(main)
        let request = try #require(InputMethodHandoff.Request(for: result, observed: []) { true })
        let denied = try #require(InputMethodHandoff.Request(for: result, observed: [running.pid]) { false })
        for plan in [request, denied] {
            #expect(!plan.mayQuit)
            #expect(InstallCoordinator.processRefusal(for: result, route: .vendor,
                inputMethodRequest: plan, processes: { [running] }) is AppMustQuitBeforeUpdate)
            try await plan.quit(result, pinnedCdhash: nil)
            await plan.restore(result.app, applied: false)
            #expect(!plan.needsManualRecovery)
        }
    }

    @Test func incompleteUserDataStopsTheUpdateButAProtectedRetryCanProceed() {
        let app = update().app
        #expect(InputMethodHandoff.backupPermitsInstall(.saved, for: app))
        #expect(InputMethodHandoff.backupPermitsInstall(.savedWithoutRuntimeState(omitted: 1), for: app))
        #expect(InputMethodHandoff.backupPermitsInstall(.skippedForEarlierInstall(.interrupted), for: app))
        for outcome: InstallCoordinator.BackupOutcome in [.savedWithoutUserData(missing: 1), .failed,
            .insufficientSpace, .cancelled, .unreadable(path: root), .skippedForEarlierInstall(.stillRunning(pid: 42))] {
            #expect(!InputMethodHandoff.backupPermitsInstall(outcome, for: app))
        }
    }

    @Test func uncertainProcessesAndIndependentWritersRefuseHandoff() {
        let result = update()
        let settings = "/Contents/Resources/Settings.app"
        let stale = NestedAppGuard.RunningProcess(pid: 43, parentPID: 1, executablePath: nil,
            launchedPath: root + main, isRegularApp: false, startedAt: Date(), userID: geteuid())
        for snapshot in [[], [process(main, pid: 0)], [process(main), process(main, pid: 43)],
                         [process(main, user: geteuid() + 1)], [process(reporter, user: geteuid() + 1)],
                         [process(main, user: nil)], [process(main, startedAt: nil)], [stale],
                         [process(settings + "/Contents/MacOS/Settings")], [process(settings + reporter)],
                         [process("/Contents/Resources/Updater")], [process(reporter + "-unknown")]] {
            #expect(InputMethodHandoff.processRefusal(for: result.app, processes: snapshot, beforeExchange: false) != nil)
            #expect(InputMethodHandoff.mainProcess(for: result, processes: snapshot) == nil)
        }
    }
}

@Suite struct WeTypeHandoffTests {
    private let id = "com.tencent.inputmethod.wetype"
    private let root = "/Library/Input Methods/WeType.app"
    private let main = "/Contents/MacOS/WeType"
    private let finder = "/Contents/PlugIns/WeTypeFinderSync.appex/Contents/MacOS/WeTypeFinderSync"

    private func update(path: String? = nil, archive: String? = nil) -> UpdateResult {
        UpdateResult(
            app: InstalledApp(name: "WeType", bundleID: id, shortVersion: "2.2.3", buildVersion: "657",
                              path: URL(fileURLWithPath: path ?? root), isMASApp: false, sparkleFeedURL: nil),
            remote: RemoteVersion(shortVersion: "3.0.4", version: "702",
                                  downloadURL: URL(string: "https://example.invalid/WeType_3.0.4_702.zip"),
                                  sourceName: "Vendor", vendorInstallerKind: .zip, nestedArchivePath: archive),
            status: .updateAvailable(latest: "3.0.4"))
    }

    @Test func onlyTheSystemInstallationAndDirectArchiveCanHandOff() {
        let settings = UpdateSettings(appStoreUpdateStrategy: .full, vendorInstallPolicy: .deferWhenRunning)
        let env = InstallEnvironment(isHelperEnabled: false, runningAppPaths: [], stagedSelfUpdates: [:])
        #expect(InputMethodHandoff.supports(update()))
        #expect(UpdatePolicy.canAutoInstall(update(), settings: settings, environment: env))
        #expect(!InputMethodHandoff.supports(update(archive: "Contents/Resources/DoubaoIme.zip")))
        for path in [NSHomeDirectory() + root, "/Applications/WeType.app", root + ".copy.app"] {
            let copy = update(path: path)
            #expect(copy.hasUpdate)
            #expect(!InputMethodHandoff.supports(copy))
            #expect(!UpdatePolicy.canAutoInstall(copy, settings: settings, environment: env))
        }
    }

    @Test func weTypeUsesItsOwnTeamAndBuildNamespace() throws {
        let result = update()
        let team = "88L2Q4487U"
        var info = ["CFBundleIdentifier": id, "CFBundleExecutable": "WeType",
                    "CFBundleVersion": "657", "CFBundleShortVersionString": "2.2.3",
                    "Wave Build Version Number": "702"]
        #expect(InputMethodHandoff.matchesInstalledCopy(result.app, info: info, team: team))
        #expect(!InputMethodHandoff.matchesInstalledCopy(result.app, info: info, team: "96L78H6LMH"))
        info["CFBundleVersion"] = "702"
        #expect(!InputMethodHandoff.matchesInstalledCopy(result.app, info: info, team: team))
        info["CFBundleShortVersionString"] = "3.0.4"
        try InputMethodHandoff.checkPayload(info, for: result)
        for (key, value) in ["CFBundleExecutable": "WeTypeUpdater", "CFBundleIdentifier": id + ".test",
                             "CFBundleVersion": "703", "CFBundleShortVersionString": "2.2.3"] {
            var changed = info
            changed[key] = value
            #expect(throws: VendorInstaller.InstallError.self) {
                try InputMethodHandoff.checkPayload(changed, for: result)
            }
        }
    }

    @Test func finderMaySurviveButSettingsAndUpdaterBlockTheSwap() {
        func process(_ path: String, pid: pid_t, user: uid_t = geteuid()) -> NestedAppGuard.RunningProcess {
            .init(pid: pid, parentPID: 1, executablePath: root + path,
                  isRegularApp: false, startedAt: Date(), userID: user)
        }
        let result = update()
        let host = process(main, pid: 10)
        let helper = process(finder, pid: 11)
        #expect(InputMethodHandoff.mainProcess(for: result, processes: [helper, host]) == host)
        #expect(InputMethodHandoff.processRefusal(for: result.app, processes: [helper], beforeExchange: true) == nil)
        #expect(InputMethodHandoff.processRefusal(for: result.app, processes: [helper, host], beforeExchange: true)
                is AppMustQuitBeforeUpdate)
        for other in [process(finder, pid: 12, user: geteuid() + 1),
                      process("/Contents/Helpers/WeTypeUpdater.app/Contents/MacOS/WeTypeUpdater", pid: 13),
                      process("/Contents/Helpers/WeTypeSettings.app/Contents/MacOS/WeTypeSettings", pid: 14),
                      process(finder + ".copy", pid: 15)] {
            #expect(InputMethodHandoff.mainProcess(for: result, processes: [host, other]) == nil)
            #expect(InputMethodHandoff.processRefusal(for: result.app, processes: [other], beforeExchange: true)
                    is AppMustQuitBeforeUpdate)
        }
    }

    @Test func interruptedInstallCanStillRetryWithWeType() {
        #expect(InputMethodHandoff.backupPermitsInstall(.skippedForEarlierInstall(.interrupted), for: update().app))
    }

    @Test func weTypeStartsOnDemandOnlyAfterASuccessfulExchange() {
        let app = update().app
        #expect(InputMethodHandoff.startsOnDemand(app, applied: true))
        #expect(!InputMethodHandoff.startsOnDemand(app, applied: false))
    }
}
