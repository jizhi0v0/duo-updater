import Foundation
import Testing
@testable import DuoUpdaterCore

@Suite struct QianwenIMETests {
    private let id = "com.qianwen.inputmethod.desktopime"
    private let location = "/Library/Input Methods/QianwenIME.app"

    private func installed(_ build: String) -> InstalledApp {
        InstalledApp(name: "QianwenIME", bundleID: id,
                     shortVersion: build.split(separator: ".").prefix(3).joined(separator: "."),
                     buildVersion: build, path: URL(fileURLWithPath: location), isMASApp: false, sparkleFeedURL: nil)
    }

    @Test func interruptedInstallCannotSubstituteForARequestedBackup() {
        let app = installed("1.2.26.41")
        #expect(InputMethodHandoff.backupPermitsInstall(.saved, for: app))
        #expect(!InputMethodHandoff.backupPermitsInstall(.skippedForEarlierInstall(.interrupted), for: app))
    }

    @Test func officialDMGOffersTheNestedPayloadOnlyForAnOlderBuild() async throws {
        let recipe = try #require(com_qianwen_inputmethod_desktopime.set.probes.first)
        let url = "https://umcdn.qianwen.com/download/37317/qwenimemac/pcqwenime@homepage_official/"
            + "QwenimeMac_V1.3.10.76_mac_pf8002_(zh-cn)_release_(Build3362953).dmg"
        let server = try RecipeVerificationTests.StubServer(body: #"{"success":true,"data":{"url":"\#(url)"}}"#)
        defer { server.stop() }
        let outcome = await VendorProbeSource().probeOutcome(recipe.with(url: server.url))
        let remote = try #require(outcome.remote)
        #expect(remote.downloadURL?.absoluteString == url)
        #expect(remote.vendorInstallerKind == .dmg)
        #expect(remote.nestedArchivePath == "Contents/Resources/QianwenIME.zip")
        #expect(remote.shortVersion == "1.3.10")
        #expect(remote.version == "1.3.10.76")
        for build in ["1.2.26.41", "1.3.10.75", "1.3.10.76", "1.3.10.77"] {
            let app = installed(build)
            let result = UpdateResult(app: app, remote: remote, status: UpdateChecker.evaluate(installed: app, remote: remote))
            #expect(result.hasUpdate == (build == "1.2.26.41" || build == "1.3.10.75"))
        }
    }
}

extension QianwenIMETests {
    private func offer(build: String = "1.2.26.41", path: String? = nil,
                       kind: VendorInstallerKind = .dmg, archive: String? = "Contents/Resources/QianwenIME.zip") -> UpdateResult {
        let source = installed(build)
        let app = InstalledApp(name: source.name, bundleID: id, shortVersion: source.shortVersion,
                               buildVersion: build, path: URL(fileURLWithPath: path ?? location),
                               isMASApp: false, sparkleFeedURL: nil)
        let remote = RemoteVersion(shortVersion: "1.3.10", version: "1.3.10.76",
                                   downloadURL: URL(string: "https://example.invalid/Installer.dmg"),
                                   sourceName: "Vendor", vendorInstallerKind: kind, nestedArchivePath: archive)
        return UpdateResult(app: app, remote: remote, status: UpdateChecker.evaluate(installed: app, remote: remote))
    }

    @Test func nonstandardCopiesStillSeeReleasesWithoutInstallation() {
        let settings = UpdateSettings(appStoreUpdateStrategy: .full, vendorInstallPolicy: .deferWhenRunning)
        let env = InstallEnvironment(isHelperEnabled: false, runningAppPaths: [], stagedSelfUpdates: [:])
        for path in [location, NSHomeDirectory() + location, "/Library/Input Methods/Renamed.app", "/Applications/QianwenIME.app"] {
            let result = offer(path: path)
            #expect(result.hasUpdate)
            #expect(UpdatePolicy.canAutoInstall(result, settings: settings, environment: env) == (path == location))
            #expect(InputMethodHandoff.supports(result) == (path == location))
        }
        #expect(!InputMethodHandoff.supports(offer(kind: .zip)))
        #expect(!InputMethodHandoff.supports(offer(archive: nil)))
    }

    @Test func signedReleaseMustMatchBothVersionsAndAdvanceAllFourComponents() throws {
        let result = offer()
        var info = ["CFBundleIdentifier": id, "CFBundleExecutable": "QianwenIME",
                    "CFBundleShortVersionString": "1.2.26", "CFBundleVersion": "1.2.26.41",
                    "QianwenSubVersion": "release", "QianwenUpdateChannel": "stable"]
        let team = "8T9NQJXDU3"
        #expect(InputMethodHandoff.matchesInstalledCopy(result.app, info: info, team: team))
        #expect(!InputMethodHandoff.matchesInstalledCopy(result.app, info: info, team: "OTHER"))
        info["CFBundleVersion"] = "1.3.10.76"
        info["CFBundleShortVersionString"] = "1.3.10"
        #expect(!InputMethodHandoff.matchesInstalledCopy(result.app, info: info, team: team))
        try InputMethodHandoff.checkPayload(info, for: result)
        try InputMethodHandoff.checkPayload(info, for: offer(build: "1.3.10.9"))
        for old in ["1.3.10.76", "1.3.10.100", "1.2.3", "1.2..4", "1.2.3.4a"] {
            #expect(throws: VendorInstaller.InstallError.self) {
                try InputMethodHandoff.checkPayload(info, for: offer(build: old))
            }
        }
        for (key, value) in ["CFBundleIdentifier": id + ".installer", "CFBundleExecutable": "QianwenIMEUpdater",
                             "CFBundleVersion": "1.3.10.77", "CFBundleShortVersionString": "1.2.26",
                             "QianwenSubVersion": "debug", "QianwenUpdateChannel": "beta"] {
            var changed = info
            changed[key] = value
            #expect(throws: VendorInstaller.InstallError.self) {
                try InputMethodHandoff.checkPayload(changed, for: result)
            }
        }
    }

    @Test func interruptedRepairCannotOverrideKnownReleaseMetadata() {
        let stable = ["CFBundleIdentifier": id, "CFBundleExecutable": "QianwenIME",
                      "CFBundleShortVersionString": "1.3.10", "CFBundleVersion": "1.3.10.76",
                      "QianwenSubVersion": "release", "QianwenUpdateChannel": "stable"]
        func permits(_ live: [String: String], team: String? = nil) -> Bool {
            InputMethodHandoff.Restore.permitsRepair(live, method: .qianwen, id: id, team: team)
        }
        #expect(permits([:]))
        #expect(permits(stable))
        #expect(!permits(stable, team: "OTHER"))
        #expect(!permits([:], team: "OTHER"))
        for (key, value) in ["CFBundleIdentifier": id + ".installer", "CFBundleExecutable": "QianwenIMEUpdater",
                             "CFBundleVersion": "1.3..76", "CFBundleShortVersionString": "1.3.9",
                             "QianwenSubVersion": "debug", "QianwenUpdateChannel": "beta"] {
            var changed = stable
            changed[key] = value
            #expect(!permits(changed))
            changed["CFBundleVersion"] = nil
            #expect(!permits(changed))
        }
    }

    @Test func interruptedRepairRequiresAnUnchangedSignerAtEveryExchange() {
        let vendor = InputMethodHandoff.Method.qianwen.team
        let stable = ["CFBundleIdentifier": id, "CFBundleExecutable": "QianwenIME",
                      "CFBundleShortVersionString": "1.3.10", "CFBundleVersion": "1.3.10.76",
                      "QianwenSubVersion": "release", "QianwenUpdateChannel": "stable"]
        func matches(_ original: String?, _ current: String?, info: [String: String] = [:]) -> Bool {
            InputMethodHandoff.Restore.repairStillMatches(info, method: .qianwen, id: id,
                                                         originalTeam: original, team: current)
        }
        #expect(matches(nil, nil, info: stable))
        #expect(!matches(nil, "OTHER", info: stable))
        #expect(!matches(nil, vendor, info: stable))
        #expect(matches(nil, nil))
        #expect(matches(vendor, vendor))
        #expect(!matches(vendor, nil))
        #expect(!matches(vendor, "OTHER"))
        #expect(!matches("OTHER", "OTHER"))
        var beta = stable
        beta["QianwenUpdateChannel"] = "beta"
        #expect(!matches(nil, nil, info: beta))
    }

    @Test func otherCopiesCanWriteTheSameDictionary() throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? files.removeItem(at: root) }
        let result = offer()
        #expect(InputMethodHandoff.requiresCompleteBackup(for: result.app))
        for folder in ["Library/Input Methods/QianwenIME.app", "Library/Input Methods/Renamed.app", "Other.app"] {
            let copy = root.appendingPathComponent(folder)
            let contents = copy.appendingPathComponent("Contents")
            try files.createDirectory(at: contents, withIntermediateDirectories: true)
            #expect(!InputMethodHandoff.isSystemCopy(copy, method: .qianwen))
            for owner in [id, "org.example.unrelated"] {
                let plist = try PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": owner],
                                                               format: .xml, options: 0)
                try plist.write(to: contents.appendingPathComponent("Info.plist"))
                for executable in ["MacOS/QianwenIME", "Helpers/QianwenIMEService.app/Contents/MacOS/QianwenIMEService"] {
                    for user in [geteuid(), geteuid() + 1] {
                        let writer = NestedAppGuard.RunningProcess(pid: 77, parentPID: 1,
                            executablePath: contents.appendingPathComponent(executable).path,
                            isRegularApp: true, startedAt: Date(), userID: user)
                        let refusal = InputMethodHandoff.processRefusal(for: result.app, processes: [writer], beforeExchange: true)
                        #expect((refusal is AppMustQuitBeforeUpdate) == (owner == id && user == geteuid()))
                    }
                }
            }
        }
    }

    @Test func unlinkedWritersStillOwnTheSharedDictionary() throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? files.removeItem(at: root) }
        let result = offer()
        let contents = root.appendingPathComponent("Renamed.app/Contents")
        let service = "Helpers/QianwenIMEService.app/Contents/"
        let writers = ["MacOS/QianwenIME", "Helpers/QianwenIMEUpdater", "Helpers/QianwenIMERelaunch",
                       "Helpers/QianwenIMEAtomicSwap", service + "MacOS/QianwenIMEService",
                       service + "Library/LoginItems/QianwenIMELoginHelper.app/Contents/MacOS/QianwenIMELoginHelper"]
        for reused in [false, true] {
            if reused {
                try files.createDirectory(at: contents, withIntermediateDirectories: true)
                let plist = try PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": "org.example.other"],
                                                               format: .xml, options: 0)
                try plist.write(to: contents.appendingPathComponent("Info.plist"))
            }
            for path in writers + ["Helpers/QianwenIME", "MacOS/QianwenIMEService",
                                   "Helpers/QianwenIMEUpdater.old", "Resources/MacOS/QianwenIME"] {
                for user: uid_t? in [nil, geteuid(), geteuid() + 1] {
                    let process = NestedAppGuard.RunningProcess(pid: 77, parentPID: 1, executablePath: nil,
                        launchedPath: contents.appendingPathComponent(path).path, isRegularApp: false, userID: user)
                    let refusal = InstallCoordinator.processRefusal(for: result, route: .vendor, processes: { [process] })
                    let blocks = writers.contains(path) && user != geteuid() + 1
                    #expect((refusal is AppMustQuitBeforeUpdate) == blocks)
                    let final = InputMethodHandoff.processRefusal(for: result.app, processes: [process], beforeExchange: true)
                    #expect((final != nil) == blocks)
                    #expect(InputMethodHandoff.mainProcess(for: result, processes: [process]) == nil)
                }
            }
        }
    }

    @MainActor @Test func neitherManualNorUnattendedUpdatesMayQuitOrIgnoreWriters() throws {
        let result = offer()
        let plan = try #require(InputMethodHandoff.Request(for: result, observed: [getpid()]) { true })
        let restore = try #require(InputMethodHandoff.Request(restoring: result, observed: [getpid()]) { true })
        #expect(!plan.mayQuit)
        #expect(!restore.mayQuit)
        for path in ["MacOS/QianwenIME", "Helpers/QianwenIMEService.app/Contents/MacOS/QianwenIMEService",
                     "Helpers/QianwenIMEUpdater", "Helpers/QianwenIMERelaunch", "Helpers/QianwenIMEAtomicSwap"] {
            let process = NestedAppGuard.RunningProcess(pid: 42, parentPID: 1,
                executablePath: location + "/Contents/" + path, isRegularApp: true, startedAt: Date(), userID: geteuid())
            #expect(InputMethodHandoff.mainProcess(for: result, processes: [process]) == nil)
            for request in [nil, plan] {
                #expect(InstallCoordinator.processRefusal(for: result, route: .vendor,
                    inputMethodRequest: request, processes: { [process] }) is AppMustQuitBeforeUpdate)
            }
        }
    }
}
