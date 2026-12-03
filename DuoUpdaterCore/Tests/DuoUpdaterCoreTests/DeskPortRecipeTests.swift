import Darwin
import Foundation
import Synchronization
import Testing
@testable import DuoUpdaterCore

@Suite struct DeskPortRecipeTests {
    @Test func aRunningDeskPortOnlyBlocksTheSameCopyAcrossTheProtocolChange() {
        let target = URL(fileURLWithPath: "/Applications/DeskPort.app")
        let legacy = Self.update(path: target, installed: "0.4.2", offered: "0.4.5")
        let running = Self.process(at: target)
        let otherCopy = Self.process(at: target.deletingLastPathComponent()
            .appendingPathComponent("Other DeskPort.app"))

        let refusal = InstallCoordinator.processRefusal(for: legacy, route: .vendor) { [running] }
        #expect(refusal is AppMustQuitBeforeUpdate)
        #expect(refusal?.localizedDescription == "Quit DeskPort, then update again.")
        #expect(InstallFailureReport.isUserFixable(refusal?.localizedDescription ?? ""))
        #expect(InstallCoordinator.processRefusal(for: legacy, route: .vendor) { [] } == nil)
        #expect(InstallCoordinator.processRefusal(for: legacy, route: .vendor) { [otherCopy] } == nil)

        let modern = Self.update(path: target, installed: "0.4.5", offered: "2.9.4")
        #expect(InstallCoordinator.processRefusal(for: modern, route: .vendor) { [running] } == nil)
        let sameProtocol = Self.update(path: target, installed: "0.4.0", offered: "0.4.2")
        #expect(InstallCoordinator.processRefusal(for: sameProtocol, route: .vendor) { [running] } == nil)
        let cask = Self.update(path: target, installed: "0.4.2", offered: "2.9.4", source: "Homebrew")
        #expect(InstallCoordinator.processRefusal(for: cask, route: .homebrew) { [running] } == nil)
    }

    @Test func aLegacyCopyLaunchedDuringApplyRefusesTheExchange() async throws {
        let target = URL(fileURLWithPath: "/Applications/DeskPort.app")
        let legacy = Self.update(path: target, installed: "0.4.2", offered: "2.9.4")
        let work = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: work) }
        let running = Mutex(false)
        let coordinator = InstallCoordinator(runningProcesses: {
            running.withLock { $0 } ? [Self.process(at: target)] : []
        })
        await #expect(throws: AppMustQuitBeforeUpdate.self) {
            try await coordinator.fetchThenSwap(
                legacy, spaceToApply: 0, progress: { _ in }, releaseAfterDownload: {},
                download: { _, _ in
                    DownloadedUpdate(archiveURL: work.appendingPathComponent("DeskPort.zip"),
                                     bytesDownloaded: 0, workDir: work)
                },
                apply: { _, _, _ in
                    let check = try #require(InPlaceSwap.preExchangeCheck)
                    // The process appears only after the earlier plan/download
                    // gates passed, just before the exchange.
                    running.withLock { $0 = true }
                    try check()
                })
        }
    }

    @Test func aLegacyCrossingCannotStartAnAdministratorSwap() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("DeskPortSwapTest-\(UUID().uuidString)")
        let apps = root.appendingPathComponent("Applications")
        let installed = apps.appendingPathComponent("DeskPort.app")
        let incoming = root.appendingPathComponent("Incoming.app")
        let marker = installed.appendingPathComponent("Contents/old")
        let fm = FileManager.default
        defer {
            chmod(apps.path, 0o755)
            try? fm.removeItem(at: root)
        }
        try fm.createDirectory(at: installed.appendingPathComponent("Contents"), withIntermediateDirectories: true)
        try fm.createDirectory(at: incoming.appendingPathComponent("Contents"), withIntermediateDirectories: true)
        try Data().write(to: marker)
        #expect(chmod(apps.path, 0o555) == 0)
        try #require(InPlaceSwap.needsElevatedReplace(target: installed))

        let shellCalls = Mutex(0)
        let result = Self.update(path: installed, installed: "0.2.0", offered: "2.9.4")
        await InPlaceSwap.$elevatedShellOverride.withValue({ _ in
            shellCalls.withLock { $0 += 1 }
            return try await ChildProcess.run("/usr/bin/false", [], onCancel: .runToCompletion)
        }) {
            do {
                try await VendorInstaller().installApp(incoming, over: result, stagedCheck: nil, refuseElevation: false)
                Issue.record("The legacy crossing should have been refused")
            } catch VendorInstaller.InstallError.deskPortNeedsManualUpdate {
                // Same developer on both sides, but the privileged route cannot
                // enforce the GUI's last-minute process check.
            } catch {
                Issue.record("Unexpected refusal: \(error)")
            }
        }
        #expect(shellCalls.withLock { $0 } == 0)
        #expect(fm.fileExists(atPath: marker.path))
    }

    @Test func onlyAnElevatedLegacyCrossingIsOfferedAsManual() {
        let path = URL(fileURLWithPath: "/Applications/DeskPort.app")
        let key = "/Applications/DeskPort.app"
        var environment = InstallEnvironment(
            isHelperEnabled: false, runningAppPaths: [], stagedSelfUpdates: [:],
            elevationRequiredPaths: [key], runtimeKeys: [path: key], inputMethods: [path: false])
        let settings = UpdateSettings(appStoreUpdateStrategy: .full, vendorInstallPolicy: .alwaysOverwrite)
        let legacy = Self.update(path: path, installed: "0.2.0", offered: "2.9.4")
        let modern = Self.update(path: path, installed: "2.9.3", offered: "2.9.4")

        #expect(UpdatePolicy.manualDeskPortUpdateReason(legacy, environment: environment) != nil)
        #expect(!UpdatePolicy.canAutoInstall(legacy, settings: settings, environment: environment, osVersion: "27.2"))
        #expect(UpdatePolicy.manualDeskPortUpdateReason(modern, environment: environment) == nil)
        #expect(UpdatePolicy.canAutoInstall(modern, settings: settings, environment: environment, osVersion: "27.2"))
        environment.elevationRequiredPaths = []
        #expect(UpdatePolicy.manualDeskPortUpdateReason(legacy, environment: environment) == nil)
        #expect(UpdatePolicy.canAutoInstall(legacy, settings: settings, environment: environment, osVersion: "27.2"))
    }

    private static func update(path: URL, installed: String, offered: String, source: String = "GitHub") -> UpdateResult {
        UpdateResult(
            app: InstalledApp(name: "DeskPort", bundleID: "io.github.keithxc.DeskPort",
                              shortVersion: installed, buildVersion: installed, path: path,
                              isMASApp: false, sparkleFeedURL: nil),
            remote: RemoteVersion(shortVersion: offered, version: nil,
                                  downloadURL: URL(string: "https://example.invalid/DeskPort.zip"),
                                  sourceName: source, vendorInstallerKind: .zip),
            status: .updateAvailable(latest: offered))
    }

    private static func process(at path: URL) -> NestedAppGuard.RunningProcess {
        NestedAppGuard.RunningProcess(
            pid: 42, parentPID: 1,
            executablePath: path.appendingPathComponent("Contents/MacOS/DeskPort").path, isRegularApp: false)
    }

    @Test func directDownloadsFollowStableGitHubAndSelectTheArm64Zip() throws {
        let rule = try #require(GitHubReleaseRegistry.rules.first {
            $0.bundleID == "io.github.keithxc.DeskPort"
        })
        #expect(rule.channel == .stable)
        #expect(!rule.usePrereleases)
        #expect(rule.recipeID == "github:keithxc/deskport:stable")
        #expect(rule.installerKind == .zip)
        #expect(rule.installTrust == .developerID)
        #expect(VendorProbeRecipe.extractVersion(from: "v0.1.1", pattern: rule.versionPattern) == "0.1.1")
        #expect(VendorProbeRecipe.extractVersion(from: "v3.0.0", pattern: rule.versionPattern) == "3.0.0")
        #expect(VendorProbeRecipe.extractVersion(from: "v0.7.2-rc.1", pattern: rule.versionPattern) == nil)
        #expect(VendorProbeRecipe.extractVersion(from: "build-deps-2026.10", pattern: rule.versionPattern) == nil)

        let macZip = "DeskPort-2.9.4-macos-arm64.zip"
        let assets = [
            "DeskPort-2.9.4-macos-arm64.dmg",
            "DeskPort-2.9.4-windows-x64-portable-full.zip",
            "DeskPort-2.9.4-linux-x86_64.tar.gz",
            macZip,
        ].map { name in
            (name: name, url: URL(fileURLWithPath: "/tmp/\(name)"), size: Int64(1) as Int64?)
        }
        let pattern = try #require(rule.installAssetPattern)
        let installer = GitHubReleaseRule.installableAsset(from: assets, matching: pattern, preferring: .arm64)
        #expect(installer?.url.lastPathComponent == macZip)
        #expect(assets.filter { $0.name.range(of: pattern, options: .regularExpression) != nil }.map(\.name) == [macZip])
        #expect("DeskPort-0.7.4-macos-arm64-r2.zip".range(of: pattern, options: .regularExpression) != nil)
    }
}
