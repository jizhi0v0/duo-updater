import Foundation
import Testing
@testable import DuoUpdaterCore

@Suite struct BaiduHandoffTests {
    private let id = "com.baidu.inputmethod.BaiduIM"
    private let location = "/Library/Input Methods/BaiduIM.app"

    private func offer(_ build: String = "6.2.1.8", path: String? = nil, url: URL? = nil) -> UpdateResult {
        let app = InstalledApp(name: "BaiduIM", bundleID: id, shortVersion: "6.2", buildVersion: build,
                               path: URL(fileURLWithPath: path ?? location), isMASApp: false, sparkleFeedURL: nil)
        let remote = RemoteVersion(shortVersion: "6.2", version: "6.2.1.9",
                                   downloadURL: url ?? com_baidu_inputmethod_BaiduIM.archiveURL, sourceName: "Vendor",
                                   vendorInstallerKind: .zip, requiresExactPackageVersion: true,
                                   nestedArchivePath: "Contents/Resources/BaiduIM.app")
        return UpdateResult(app: app, remote: remote, status: UpdateChecker.evaluate(installed: app, remote: remote))
    }

    @Test func onlyAnOlderStandardCopyCanUseTheWebsiteZIP() {
        let settings = UpdateSettings(appStoreUpdateStrategy: .full, vendorInstallPolicy: .deferWhenRunning)
        let env = InstallEnvironment(isHelperEnabled: false, runningAppPaths: [], stagedSelfUpdates: [:])
        func permitted(_ result: UpdateResult) -> Bool {
            UpdatePolicy.canAutoInstall(result, settings: settings, environment: env)
        }
        #expect(permitted(offer()))
        #expect(!permitted(offer("6.2.1.23")))
        #expect(!permitted(offer("6.2..8")))
        #expect(!permitted(offer("6.1.1.8")))
        #expect(!permitted(offer(url: URL(string: "https://example.invalid/preview.zip"))))
        for path in [NSHomeDirectory() + location, "/Library/Input Methods/Renamed.app", "/Applications/BaiduIM.app"] {
            let result = offer(path: path)
            #expect(result.hasUpdate)
            #expect(!permitted(result))
        }
    }

    @Test func rejectsChangedTargetRollingReleaseAndOtherWriters() throws {
        let result = offer()
        var info = ["CFBundleIdentifier": id, "CFBundleExecutable": "BaiduIM",
                    "CFBundleShortVersionString": "6.2", "CFBundleVersion": "6.2.1.8"]
        #expect(InputMethodHandoff.matchesInstalledCopy(result.app, info: info, team: "738UU3Y57V"))
        #expect(!InputMethodHandoff.matchesInstalledCopy(result.app, info: info, team: "OTHER"))
        info["CFBundleVersion"] = "6.2.1.9"
        #expect(!InputMethodHandoff.matchesInstalledCopy(result.app, info: info, team: "738UU3Y57V"))
        try InputMethodHandoff.checkPayload(info, for: result)
        info["CFBundleVersion"] = "6.2.1.23"
        #expect(throws: VendorInstaller.InstallError.self) { try InputMethodHandoff.checkPayload(info, for: result) }
        for path in ["/Applications/Renamed.app/Contents/Resources/enableInput",
                     "/Applications/Renamed.app/Contents/baiduService", location + "/Contents/MacOS/BaiduIM", location + "/Contents/baiduService",
                     location + "/Contents/Resources/enableInput", NSHomeDirectory() + location + "/Contents/MacOS/BaiduIM"] {
            let process = NestedAppGuard.RunningProcess(pid: 24, parentPID: 1, executablePath: nil,
                launchedPath: path, isRegularApp: false, startedAt: Date(), userID: geteuid())
            #expect(InputMethodHandoff.processRefusal(for: result.app, processes: [process],
                                                      beforeExchange: true) is AppMustQuitBeforeUpdate)
        }
        #expect(!InputMethodHandoff.backupPermitsInstall(.skippedForEarlierInstall(.interrupted), for: result.app))
    }
}
