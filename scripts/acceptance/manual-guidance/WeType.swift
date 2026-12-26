import AppKit
import DuoUpdaterCore

@MainActor
struct WeTypeProbe {
    let location = "/Library/Input Methods/WeType.app"

    func offer(_ path: String? = nil) -> UpdateResult {
        let app = InstalledApp(name: "WeType", bundleID: "com.tencent.inputmethod.wetype",
                               shortVersion: "2.2.3", buildVersion: "657",
                               path: URL(fileURLWithPath: path ?? location), isMASApp: false, sparkleFeedURL: nil)
        let remote = RemoteVersion(shortVersion: "3.0.4", version: "702",
                                   downloadURL: URL(string: "https://example.invalid/WeType_3.0.4_702.zip"),
                                   sourceName: "Vendor", vendorInstallerKind: .zip)
        return UpdateResult(app: app, remote: remote, status: UpdateChecker.evaluate(installed: app, remote: remote))
    }

    func checkRows(_ model: AppListModel) throws {
        for path in [location, NSHomeDirectory() + location, "/Applications/WeType.app", location] {
            let result = offer(path)
            let eligible = path == location
            let route: UpdateRoute = eligible ? .autoInstall : .detectionOnly
            model.supplyGuidanceResult(result, digest: false)
            try require(result.hasUpdate && model.canAutoInstall(result) == eligible
                        && model.rowState(for: result) == .updateAvailable(route)
                        && InputMethodHandoff.supports(result) == eligible,
                        "WeType must offer installation only at the system input method path")
        }
    }

    func checkAuthority(_ model: AppListModel) throws {
        let result = offer()
        model.supplyGuidanceResult(result, digest: false, running: true)
        let previous = model.prefs.autoRestartAfterUpdate
        defer { model.prefs.autoRestartAfterUpdate = previous }
        for enabled in [false, true] {
            model.prefs.autoRestartAfterUpdate = enabled
            guard let request = model.prepareHandoffFixture(result, observed: [getpid()]) else {
                throw Failure("Missing WeType request")
            }
            try require(InputMethodHandoff.hasQuitAuthority(request) == enabled,
                        "WeType did not respect restart permission")
        }
        let automatic = AutomaticInstall.$active.withValue(true) {
            model.prepareHandoffFixture(result, observed: [getpid()])
        }
        try require(automatic == nil, "Manual request for automatic WeType install")
    }

    func checkExchange() throws {
        func process(_ suffix: String, _ pid: pid_t, user: uid_t = geteuid()) -> NestedAppGuard.RunningProcess {
            .init(pid: pid, parentPID: 1, executablePath: location + "/Contents/" + suffix,
                  isRegularApp: false, startedAt: Date(), userID: user)
        }
        let result = offer()
        let main = process("MacOS/WeType", 41)
        let finder = "PlugIns/WeTypeFinderSync.appex/Contents/MacOS/WeTypeFinderSync"
        let retained = process(finder, 42)
        try require(InputMethodHandoff.mainProcess(for: result, processes: [main, retained]) == main
                    && InputMethodHandoff.permitsExchange(result.app, [retained]),
                    "Finder extension should survive, without being selected for quit")
        for blocker in [process("Helpers/WeTypeUpdater.app/Contents/MacOS/WeTypeUpdater", 43),
                        process("MacOS/WeTypeSettings.app/Contents/MacOS/WeTypeSettings", 44),
                        process(finder + ".other", 45), process(finder, 46, user: geteuid() + 1),
                        process("MacOS/WeType", 47)] {
            try require(InputMethodHandoff.mainProcess(for: result, processes: [main, blocker]) == nil
                        && !InputMethodHandoff.permitsExchange(result.app, [retained, blocker]),
                        "Unsafe WeType process allowed quit or exchange")
        }
    }
}
