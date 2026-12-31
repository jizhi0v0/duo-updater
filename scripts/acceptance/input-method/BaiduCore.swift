import Foundation

// Exercise the system path as a policy input only. The signed payload and all
// filesystem operations belong to the supervisor's private home.
public enum BaiduAcceptance {
    private enum Failure: Error { case eligibility, payload, writer, signature, redirection }
    private static let id = "com.baidu.inputmethod.BaiduIM"
    private static let location = "/Library/Input Methods/BaiduIM.app"

    private static func offer(path: String = location, build: String = "6.2.1.8") -> UpdateResult {
        let app = InstalledApp(name: "BaiduIM", bundleID: id, shortVersion: "6.2", buildVersion: build,
                               path: URL(fileURLWithPath: path), isMASApp: false, sparkleFeedURL: nil)
        let remote = RemoteVersion(shortVersion: "6.2", version: "6.2.1.9",
                                   downloadURL: com_baidu_inputmethod_BaiduIM.archiveURL, sourceName: "Vendor",
                                   vendorInstallerKind: .zip, requiresExactPackageVersion: true,
                                   nestedArchivePath: "Contents/Resources/BaiduIM.app")
        return UpdateResult(app: app, remote: remote, status: UpdateChecker.evaluate(installed: app, remote: remote))
    }

    public static func run() async throws {
        let result = offer()
        let settings = UpdateSettings(appStoreUpdateStrategy: .full, vendorInstallPolicy: .deferWhenRunning)
        let env = InstallEnvironment(isHelperEnabled: false, runningAppPaths: [], stagedSelfUpdates: [:],
                                     elevationRequiredPaths: [location])
        func allowed(_ offer: UpdateResult) -> Bool {
            UpdatePolicy.canAutoInstall(offer, settings: settings, environment: env)
        }
        guard allowed(result), UpdatePolicy.requiresElevatedInstall(result, environment: env),
              !allowed(offer(build: "6.2.1.23")), !allowed(offer(build: "6.2..8")),
              !allowed(offer(path: "/Library/Input Methods/Renamed.app")),
              !allowed(offer(path: NSHomeDirectory() + location)),
              InputMethodHandoff.requiresCompleteBackup(for: result.app)
        else { throw Failure.eligibility }
        print("CASE baidu-offer")

        let stopped = NestedAppGuard.RunningProcess(pid: 1, parentPID: 0, executablePath: "/sbin/launchd",
                                                   isRegularApp: false, startedAt: Date(), userID: 0)
        guard InputMethodHandoff.processRefusal(for: result.app, processes: [stopped], beforeExchange: true) == nil
        else { throw Failure.writer }
        for suffix in ["MacOS/BaiduIM", "Resources/enableInput", "baiduService"] {
            let process = NestedAppGuard.RunningProcess(pid: 73, parentPID: 1,
                executablePath: location + "/Contents/" + suffix, isRegularApp: false, startedAt: Date(),
                userID: suffix == "baiduService" ? 0 : geteuid())
            guard InputMethodHandoff.processRefusal(for: result.app, processes: [stopped, process],
                                                    beforeExchange: true) is AppMustQuitBeforeUpdate
            else { throw Failure.writer }
        }
        print("CASE baidu-running-writers")

        let root = DuoStateDirectory.base.appending(path: "BaiduFixture")
        let files = FileManager.default
        guard let zip = Bundle.main.url(forResource: "BaiduIMInstaller", withExtension: "zip") else { throw Failure.payload }
        try files.createDirectory(at: root, withIntermediateDirectories: false)
        let stub = try await ArchiveExtractor.extractApp(from: zip, workDir: root)
        let relative = com_baidu_inputmethod_BaiduIM.payloadPath
        let payload = try await VendorInstaller.unwrapNestedPayload(at: relative, inside: stub, workDir: root)
        guard try SignatureVerifier.verifyCodeSignatureCapturingCdhash(appAt: stub) != nil,
              try SignatureVerifier.verifyCodeSignatureCapturingCdhash(appAt: payload) != nil,
              payload.lastPathComponent == "BaiduIM.app" else { throw Failure.signature }
        var info = SignatureVerifier.infoPlist(of: payload)
        guard info["CFBundleIdentifier"] as? String == "com.duoupdater.acceptance.ime-fixture"
        else { throw Failure.payload }
        info["CFBundleIdentifier"] = id
        try InputMethodHandoff.checkPayload(info, for: result)
        info["CFBundleVersion"] = "6.2.1.23"
        do {
            try InputMethodHandoff.checkPayload(info, for: result)
            throw Failure.payload
        } catch VendorInstaller.InstallError.packageVersionMismatch { }
        let external = root.appending(path: "Moved.app")
        try files.moveItem(at: payload, to: external)
        try files.createSymbolicLink(at: payload, withDestinationURL: external)
        do {
            _ = try await VendorInstaller.unwrapNestedPayload(at: relative, inside: stub, workDir: root)
            throw Failure.redirection
        } catch VendorInstaller.InstallError.nestedPayloadMissing { }
        try files.removeItem(at: root)
        print("CASE baidu-signed-payload")
        try await exchange(in: root, refuse: true)
        print("CASE baidu-exchange-refusal")
        try await exchange(in: root, refuse: false)
        print("CASE baidu-exchange")
    }

    // Exercise the production writer and its final approval handshake in a
    // user-owned sandbox. Administrator authorization and root staging are
    // checked separately in the VM with the actual vendor application.
    private static func exchange(in root: URL, refuse: Bool) async throws {
        typealias Identity = BaiduContentsRotation.Identity
        let files = FileManager.default
        let app = root.appending(path: "BaiduIM.app")
        let live = app.appending(path: "Contents")
        try files.createDirectory(at: live, withIntermediateDirectories: true)
        guard let outer = try Identity.read(app), let original = try Identity.read(live) else { throw Failure.payload }
        let rotation = BaiduContentsRotation(source: root, target: app, currentHash: "", newHash: "",
                                               outer: outer, contents: original)
        let replacement = rotation.staged.appending(path: "Contents")
        try files.createDirectory(at: replacement, withIntermediateDirectories: true)
        guard let incoming = try Identity.read(replacement), incoming != original else { throw Failure.payload }
        do {
            _ = try await rotation.apply(restore: nil, check: {
                if refuse { throw Failure.writer }
            }, run: { _ in
                try await ChildProcess.run("/bin/sh", ["-c", rotation.exchangeShell], onCancel: .runToCompletion)
            })
            guard !refuse else { throw Failure.payload }
        } catch Failure.writer where refuse {}
        guard try Identity.read(app) == outer, try Identity.read(live) == (refuse ? original : incoming),
              try Identity.read(replacement) == (refuse ? incoming : original) else { throw Failure.payload }
        try files.removeItem(at: root)
    }
}
