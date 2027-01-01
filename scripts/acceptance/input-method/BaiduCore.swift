import Foundation
import Synchronization

// Only the network, process list, test signer and authorization boundary are
// supplied by this probe. Use the real ZIP reader, coordinator and swap.
public enum BaiduLab {
    private enum Failure: Error { case setup, wrongOffer, unexpectedWrite, wrongOutcome, missingCheck }
    static let id = com_baidu_inputmethod_BaiduIM.bundleID
    static let root = DuoStateDirectory.base.appending(path: "BaiduLab")
    static let target = root.appending(path: "Library/Input Methods/BaiduIM.app")
    static var files: FileManager { .default }
    public static func isFixture(_ row: UpdateResult) -> Bool {
        active && row.app.path == target && row.app.bundleID == id
    }
    public typealias CLI = @Sendable (UpdateResult, Bool) async throws -> Void
    @TaskLocal static var cliRunner: CLI?
    private static let concurrent = root.appending(path: "Other.app")
    private enum Scenario: String, Sendable {
        case success, mainWriter, cli, cliFailure, linkedPayload, linkedTarget, publisherOuter, publisherInner, otherCopy, unlinked, service, replaced, changed, wrongOuter, foreignOuter, wrongInner, otherSigner
        case wrongShort, wrongBuild, badStage, writable, badService
    }
    private struct State: Sendable {
        var scenario: Scenario?
        var downloads = 0
        var late = false
    }
    private static let state = Mutex(State())
    static var vendorBaseline: Bool { state.withLock { $0.scenario == .publisherOuter } }
    static var active: Bool { state.withLock { $0.scenario != nil } }

    static func installFixture(_ name: String) async throws {
        guard let archive = Bundle.main.url(forResource: name, withExtension: "zip") else { throw Failure.setup }
        let work = root.appending(path: UUID().uuidString)
        try files.createDirectory(at: work, withIntermediateDirectories: false)
        let app = try await ArchiveExtractor.extractApp(from: archive, workDir: work)
        try files.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        try files.moveItem(at: app, to: target)
        try files.removeItem(at: work)
        for url in [root.appending(path: "Library"), target.deletingLastPathComponent(), target, target.appending(path: "Contents")] {
            try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        }
    }

    static func withRestoreWriter(_ restore: () async throws -> Void) async throws {
        state.withLock { $0 = State(scenario: .mainWriter) }
        defer { state.withLock { $0 = State(scenario: .success) } }
        do {
            try await restore()
            throw Failure.wrongOutcome
        } catch InPlaceSwap.SwapError.invalidTarget(let message) {
            guard message.contains("before restoring"), state.withLock({ $0.late }) else { throw Failure.missingCheck }
        }
    }

    static func snapshot() -> [NestedAppGuard.RunningProcess] {
        var rows: [NestedAppGuard.RunningProcess] = [
            .init(pid: 1, parentPID: 0, executablePath: "/sbin/launchd", isRegularApp: false, startedAt: Date(), userID: 0)
        ]
        guard BaiduWriter.staging else { return rows }
        let scenario = state.withLock { value in
            if !value.late && value.scenario == .replaced {
                // A vendor install completes while the administrator dialog is up.
                guard renamex_np(concurrent.path, target.path, UInt32(RENAME_SWAP)) == 0 else { return Optional<Scenario>.none }
            }
            value.late = true
            return value.scenario
        }
        let other = root.appending(path: "Applications/Renamed.app/Contents/Resources/enableInput").path
        switch scenario {
        case .otherCopy, .unlinked:
            rows.append(.init(pid: 71, parentPID: 1, executablePath: scenario == .unlinked ? nil : other,
                              launchedPath: other, isRegularApp: false, startedAt: Date(), userID: geteuid()))
        case .mainWriter:
            rows.append(.init(pid: getpid(), parentPID: 1, executablePath: target.path + "/Contents/MacOS/BaiduIM",
                              isRegularApp: true, startedAt: Date(), userID: geteuid()))
        case .service:
            rows.append(.init(pid: 72, parentPID: 1, executablePath: target.path + "/Contents/baiduService",
                              isRegularApp: false, startedAt: Date(), userID: 0))
        default: break
        }
        return rows
    }

    static func transport(_ url: URL, into work: URL) throws -> URL {
        guard url.absoluteString == com_baidu_inputmethod_BaiduIM.archiveURL.absoluteString else { throw Failure.wrongOffer }
        let scenario = state.withLock { $0.downloads += 1; return $0.scenario }
        let name: String = switch scenario {
        case .linkedPayload: "LinkedPayload"
        case .publisherOuter, .publisherInner: "Publisher"
        case .wrongOuter: "WrongOuter"
        case .foreignOuter: "ForeignOuter"
        case .wrongInner: "RollWrongInner"
        case .otherSigner: "RollOtherSigner"
        case .wrongShort: "RollWrongShort"
        case .wrongBuild: "RollWrongBuild"
        default: "Website"
        }
        guard let archive = Bundle.main.url(forResource: name, withExtension: "zip") else { throw Failure.setup }
        let copy = work.appending(path: "BaiduIMInstaller.zip")
        try files.copyItem(at: archive, to: copy)
        return copy
    }

    private static func discover(_ resource: String = "Website") async throws -> RemoteVersion {
        guard let zip = Bundle.main.url(forResource: resource, withExtension: "zip") else { throw Failure.setup }
        return try await BaiduOffer.discover(zip)
    }

    static func result(_ remote: RemoteVersion, path: URL = target, build: String = "6.0.3.66") -> UpdateResult {
        let app = InstalledApp(name: "BaiduIM", bundleID: id,
            shortVersion: build.split(separator: ".").prefix(2).joined(separator: "."), buildVersion: build,
            path: path, isMASApp: false, sparkleFeedURL: nil)
        return UpdateResult(app: app, remote: remote, status: UpdateChecker.evaluate(installed: app, remote: remote))
    }

    private static func checkRoutes(_ remote: RemoteVersion) async throws {
        let settings = UpdateSettings(appStoreUpdateStrategy: .full, vendorInstallPolicy: .deferWhenRunning)
        let env = InstallEnvironment(isHelperEnabled: false, runningAppPaths: [], stagedSelfUpdates: [:],
                                     elevationRequiredPaths: [target.path])
        func allowed(_ row: UpdateResult) -> Bool {
            UpdatePolicy.canAutoInstall(row, settings: settings, environment: env)
        }
        guard allowed(result(remote)), UpdatePolicy.requiresElevatedInstall(result(remote), environment: env),
              !allowed(result(remote, build: "6.2.1.23")), !allowed(result(remote, build: "6.2..8")),
              !allowed(result(remote, path: root.appending(path: "User/Library/Input Methods/BaiduIM.app"))),
              !allowed(result(remote, path: root.appending(path: "Library/Input Methods/Renamed.app")))
        else { throw Failure.wrongOffer }
        print("CASE baidu-offer")
        let live = target.appending(path: "Contents")
        let before = try BaiduBundleExchange.Identity.read(live)
        let outer = try BaiduBundleExchange.Identity.read(target)
        let work = root.appending(path: "download")
        try files.createDirectory(at: work, withIntermediateDirectories: false)
        let file = try transport(com_baidu_inputmethod_BaiduIM.archiveURL, into: work)
        let data = DownloadedUpdate(archiveURL: file, bytesDownloaded: 0, workDir: work)
        let stash = LocalStagedInstaller(archiveURL: data.archiveURL, kind: .zip, version: remote.versionSide, bundleID: id, bytes: 0)
        for variant in 0...2 {
            let altered = RemoteVersion(shortVersion: remote.shortVersion, version: remote.version,
                downloadURL: variant == 0 ? URL(string: "https://example.invalid/preview.zip") : remote.downloadURL,
                sourceName: "Vendor", vendorInstallerKind: .zip, requiresExactPackageVersion: true,
                nestedArchivePath: variant == 1 ? "Contents/Resources/Other.app" : remote.nestedArchivePath)
            let file = DownloadedUpdate(archiveURL: data.archiveURL, bytesDownloaded: 0,
                workDir: data.workDir, localStash: variant == 2 ? stash : nil)
            do {
                _ = try await VendorInstaller.unpackVerified(altered, download: file, bundleName: "BaiduIM",
                    recipeBundleID: id, onStage: { _ in }, vetStub: VendorInstaller.stubSignedByTeam(of: target))
                throw Failure.unexpectedWrite
            } catch VendorInstaller.InstallError.packageEditionMismatch {}
            guard try BaiduBundleExchange.Identity.read(live) == before, try BaiduBundleExchange.Identity.read(target) == outer,
                  try files.contentsOfDirectory(atPath: data.workDir.path) == ["BaiduIMInstaller.zip"]
            else { throw Failure.unexpectedWrite }
        }
        try files.removeItem(at: data.workDir)
    }

    private static func prepare() throws {
        try files.createDirectory(at: root, withIntermediateDirectories: false)
        try files.setAttributes([.groupOwnerAccountID: getegid()], ofItemAtPath: root.path)
    }

    @MainActor private static func exercise(_ scenario: Scenario, remote: RemoteVersion) async throws {
        state.withLock { $0 = State(scenario: scenario) }
        try prepare()
        defer { try? files.removeItem(at: root) }
        let fault: BaiduWriter.Fault = switch scenario {
        case .badStage: .badStage
        case .badService: .badService
        case .writable: .writable
        default: .none
        }
        BaiduWriter.reset(fault)
        BaiduAcquisition.reset()
        if scenario == .replaced {
            try await installFixture("BaiduPrior")
            try files.moveItem(at: target, to: concurrent)
        }
        let expected = scenario == .replaced ? concurrent : target
        let baseline: String = switch scenario {
        case .publisherOuter: "VendorBaseline"
        case .publisherInner: "TestBaseline"
        case .changed: "BaiduPrior"
        default: "BaiduOld"
        }
        try await installFixture(baseline)
        #if BAIDU_EXCHANGE
        if scenario == .publisherOuter || scenario == .publisherInner {
            try await checkPublisherPair()
        }
        #endif
        if scenario == .otherCopy {
            let other = root.appending(path: "Applications/Renamed.app")
            try files.createDirectory(at: other.deletingLastPathComponent(), withIntermediateDirectories: true)
            try files.copyItem(at: target, to: other)
        }
        let profile = [root.appending(path: "Library/Application Support/BaiduInput/words"),
                       root.appending(path: "Library/Preferences/\(id).plist")]
        for file in profile {
            try files.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(file.lastPathComponent.utf8).write(to: file)
        }
        let live = target.appending(path: "Contents")
        if scenario == .success {
            try await checkRoutes(remote)
            try await BaiduAcquisition.run(remote)
            state.withLock { $0.downloads = 0 }
        }
        if scenario == .linkedTarget {
            guard let original = try BaiduBundleExchange.Identity.read(target),
                  let originalContents = try BaiduBundleExchange.Identity.read(live),
                  let signed = try SignatureVerifier.verifyCodeSignatureCapturingCdhash(appAt: target) else { throw Failure.setup }
            try files.moveItem(at: target, to: concurrent)
            try files.createSymbolicLink(at: target, withDestinationURL: concurrent)
            do {
                let row = result(remote)
                let coordinator = InstallCoordinator(runningProcesses: snapshot, agentProcesses: { [] },
                                                     signalAgent: { _, _ in BaiduWriter.processAction() })
                _ = try await coordinator.perform(row, route: .vendor, installedPopulation: [row.app],
                                                  digestOnlyAllowed: false, progress: { _ in })
                throw Failure.unexpectedWrite
            } catch InPlaceSwap.SwapError.invalidTarget {}
            guard try BaiduBundleExchange.Identity.read(concurrent) == original,
                  try BaiduBundleExchange.Identity.read(concurrent.appending(path: "Contents")) == originalContents,
                  try SignatureVerifier.verifyCodeSignatureCapturingCdhash(appAt: concurrent) == signed,
                  !InputMethodHandoff.supports(result(remote)), !com_baidu_inputmethod_BaiduIM.isEligible(result(remote).app),
                  try files.destinationOfSymbolicLink(atPath: target.path) == concurrent.path,
                  try profile.allSatisfy({ try Data(contentsOf: $0) == Data($0.lastPathComponent.utf8) }),
                  BaiduWriter.attempts == 0, !BaiduWriter.attemptedProcessAction else { throw Failure.unexpectedWrite }
            try BaiduAcquisition.verify(downloads: 0)
            return
        }
        let row = result(remote)
        guard let old = try SignatureVerifier.verifyCodeSignatureCapturingCdhash(appAt: expected),
              let outer = try BaiduBundleExchange.Identity.read(expected),
              let before = try BaiduBundleExchange.Identity.read(expected.appending(path: "Contents")),
              let request = InputMethodHandoff.Request(for: row, observed: scenario == .mainWriter ? [getpid()] : [], permits: {
                  if scenario == .mainWriter { BaiduWriter.processAction() }
                  return true
              }),
              !request.mayQuit else { throw Failure.setup }
        let coordinator = InstallCoordinator(runningProcesses: snapshot, agentProcesses: { [] },
                                             signalAgent: { _, _ in BaiduWriter.processAction() })
        if scenario == .cli || scenario == .cliFailure {
            guard let cliRunner else { throw Failure.setup }
            let failed = scenario == .cliFailure
            if failed {
                let support = profile[0].deletingLastPathComponent()
                let moved = root.appending(path: "Redirected")
                try files.moveItem(at: support, to: moved)
                try files.createSymbolicLink(at: support, withDestinationURL: moved)
            }
            try await BackupStore.$rootOverride.withValue(root.appending(path: "CLIStore")) {
                try await BackupStore.$destinationOverride.withValue(.local) {
                    try await InstallJournal.$rootOverride.withValue(root.appending(path: "CLIJournal")) {
                        try await cliRunner(row, failed)
                    }
                    let key = BackupStore.key(bundleID: id, path: target)
                    if failed {
                        guard BackupStore.backup(forKey: key) == nil, BaiduWriter.attempts == 0,
                              try BaiduBundleExchange.Identity.read(target) == outer,
                              try BaiduBundleExchange.Identity.read(live) == before,
                              try SignatureVerifier.verifyCodeSignatureCapturingCdhash(appAt: target) == old
                        else { throw Failure.unexpectedWrite }
                    } else {
                        try BaiduWriter.verify(applied: true)
                        guard let saved = BackupStore.backup(forKey: key),
                              try SignatureVerifier.verifyCodeSignatureCapturingCdhash(appAt: saved.bundlePath) == old,
                              SignatureVerifier.infoPlist(of: target)["CFBundleVersion"] as? String == "6.2.1.9"
                        else { throw Failure.missingCheck }
                        let data = saved.bundlePath.deletingLastPathComponent().appending(path: "UserData")
                        for (file, relative) in zip(profile, ["Application_Support-BaiduInput/words", "Preferences-" + profile[1].lastPathComponent]) {
                            guard try Data(contentsOf: data.appending(path: relative)) == Data(file.lastPathComponent.utf8)
                            else { throw Failure.missingCheck }
                        }
                    }
                }
            }
            try BaiduAcquisition.verify(downloads: failed ? 0 : 1)
            guard !BaiduWriter.attemptedProcessAction,
                  try profile.allSatisfy({ try Data(contentsOf: $0) == Data($0.lastPathComponent.utf8) })
            else { throw Failure.unexpectedWrite }
            return
        }
        let applied = scenario == .success
        let race = [.mainWriter, .otherCopy, .unlinked, .service].contains(scenario)
        do {
            let outcome = try await coordinator.perform(row, route: .vendor, installedPopulation: [row.app],
                digestOnlyAllowed: false, inputMethodRequest: request, progress: { _ in })
            guard applied, outcome.applied, outcome.appNotRestored == nil else { throw Failure.wrongOutcome }
        } catch is AppMustQuitBeforeUpdate where race {
        } catch InPlaceSwap.SwapError.invalidTarget where scenario == .changed || scenario == .replaced {
        } catch VendorInstaller.InstallError.packageVersionMismatch(let expected, let actual) {
            guard expected == remote.versionSide, [.wrongShort, .wrongBuild].contains(scenario),
                  actual == VersionSide(marketing: scenario == .wrongShort ? "6.3" : "6.2",
                                        build: scenario == .wrongShort ? "6.2.1.9" : "6.2.1.23")
            else { throw Failure.wrongOutcome }
        } catch VendorInstaller.InstallError.packageEditionMismatch where scenario == .wrongOuter {
        } catch VendorInstaller.InstallError.nestedPayloadMissing where scenario == .linkedPayload {
        } catch SignatureVerifier.VerifyError.teamIdentifierMismatch(let installed, let downloaded)
            where scenario == .publisherOuter || scenario == .publisherInner {
            guard let testTeam = try SignatureVerifier.teamIdentifier(at: Bundle.main.bundleURL),
                  installed == (scenario == .publisherOuter ? "738UU3Y57V" : testTeam),
                  downloaded == (scenario == .publisherOuter ? testTeam : "738UU3Y57V"), installed != downloaded
            else { throw Failure.wrongOutcome }
        } catch is SignatureVerifier.VerifyError where [.wrongInner, .otherSigner, .foreignOuter].contains(scenario) {
        } catch is InPlaceSwap.SwapError where fault != .none {}
        let observed = state.withLock { $0 }
        if applied || race || fault != .none {
            try BaiduWriter.verify(applied: applied)
        } else if scenario == .replaced {
            guard BaiduWriter.attempts == 1, !BaiduWriter.staging,
                  SignatureVerifier.infoPlist(of: concurrent)["CFBundleVersion"] as? String == "6.0.3.66"
            else { throw Failure.unexpectedWrite }
        } else if BaiduWriter.attempts != 0 { throw Failure.unexpectedWrite }
        let build = applied ? "6.2.1.9" : ([.changed, .replaced].contains(scenario) ? "5.7.0.16" : "6.0.3.66")
        try BaiduAcquisition.verify(downloads: scenario == .changed ? 0 : 1)
        guard observed.downloads == (scenario == .changed ? 0 : 1), observed.late == (applied || race || scenario == .replaced),
              !BaiduWriter.attemptedProcessAction, !request.needsManualRecovery,
              let disk = try SignatureVerifier.verifyCodeSignatureCapturingCdhash(appAt: target),
              let current = try BaiduBundleExchange.Identity.read(target), (outer != current) == applied,
              (old != disk) == applied, (try BaiduBundleExchange.Identity.read(live) != before) == applied,
              SignatureVerifier.infoPlist(of: target)["CFBundleVersion"] as? String == build,
              try profile.allSatisfy({ try Data(contentsOf: $0) == Data($0.lastPathComponent.utf8) })
        else { throw Failure.missingCheck }
    }

    #if BAIDU_EXCHANGE
    // Validate the other layer independently: an outer refusal otherwise
    // says nothing about whether its payload could have been installed.
    private static func checkPublisherPair() async throws {
        guard let archive = Bundle.main.url(forResource: "Publisher", withExtension: "zip"),
              let testTeam = try SignatureVerifier.teamIdentifier(at: Bundle.main.bundleURL),
              testTeam != "738UU3Y57V", id == "com.baidu.inputmethod.BaiduIM" else { throw Failure.setup }
        let work = root.appending(path: "controls")
        try files.createDirectory(at: work, withIntermediateDirectories: false)
        defer { try? files.removeItem(at: work) }
        let stub = try await ArchiveExtractor.extractApp(from: archive, workDir: work)
        let inner = try await VendorInstaller.unwrapNestedPayload(
            at: com_baidu_inputmethod_BaiduIM.payloadPath, inside: stub, workDir: work)
        func check(_ app: URL, _ identifier: String, _ team: String, _ short: String, _ build: String) throws {
            let info = SignatureVerifier.infoPlist(of: app)
            guard info["CFBundleIdentifier"] as? String == identifier,
                  info["CFBundleShortVersionString"] as? String == short,
                  info["CFBundleVersion"] as? String == build,
                  try SignatureVerifier.signingIdentifier(at: app) == identifier,
                  try SignatureVerifier.teamIdentifier(at: app) == team,
                  CLIToolTrust.signature(of: app, teamIdentifier: team, signingIdentifier: identifier) == .vendor
            else { throw Failure.setup }
        }
        try check(target, id, vendorBaseline ? "738UU3Y57V" : testTeam, "6.0", "6.0.3.66")
        try check(stub, "com.duoupdater.acceptance.baidu-installer", testTeam, "6.2", "6.2.1.9")
        try check(inner, id, "738UU3Y57V", "6.2", "6.2.1.9")
        if vendorBaseline {
            try await SignatureVerifier.verifyInstallArtifact(downloadedApp: inner, installedApp: target)
        } else {
            try VendorInstaller.stubSignedByTeam(of: target)(stub)
        }
    }

    @MainActor public static func runExchange() async throws {
        state.withLock { $0 = State(scenario: .success) }
        defer { state.withLock { $0 = State() } }
        let remote = try await discover("Publisher")
        try await InPlaceSwap.$elevatedShellOverride.withValue(BaiduWriter.run) {
            try await InputMethodDataBackup.$homeOverride.withValue(root) {
                try await exercise(.publisherOuter, remote: remote)
                try await exercise(.publisherInner, remote: remote)
            }
        }
        print("CASE baidu-publisher")
        try await BaiduPrivileged.run()
    }
    #endif

    @MainActor public static func run(cli: @escaping CLI) async throws {
        try await $cliRunner.withValue(cli) { try await runScenarios() }
    }

    @MainActor private static func runScenarios() async throws {
        state.withLock { $0 = State(scenario: .success) }
        defer { state.withLock { $0 = State() } }
        let remote = try await discover()
        try await InPlaceSwap.$elevatedShellOverride.withValue(BaiduWriter.run) {
            try await InputMethodDataBackup.$homeOverride.withValue(root) {
                for scenario: Scenario in [.success, .mainWriter, .cli, .cliFailure, .linkedTarget, .linkedPayload,
                                            .otherCopy, .unlinked, .service, .changed, .replaced, .wrongOuter,
                                            .foreignOuter, .wrongInner, .otherSigner, .wrongShort, .wrongBuild,
                                            .badStage, .writable, .badService] {
                    do { try await exercise(scenario, remote: remote) }
                    catch {
                        FileHandle.standardError.write(Data("Baidu fixture failed at \(scenario.rawValue)\n".utf8))
                        throw error
                    }
                }
            }
            print("CASE baidu-linked-paths")
            print("CASE baidu-cli")
            print("CASE baidu-main-writer")
            print("CASE baidu-running-writers")
            print("CASE baidu-signed-payload")
            print("CASE baidu-exchange-refusal")
            print("CASE baidu-exchange")
            state.withLock { $0 = State(scenario: .success) }
            try prepare()
            defer { try? files.removeItem(at: root) }
            try await BaiduRestore.run()
        }
    }
}
