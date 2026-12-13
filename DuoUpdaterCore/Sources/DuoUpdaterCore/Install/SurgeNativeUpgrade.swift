import AppKit

/// Surge can retain VIF Lockdown across its own update relaunch. A normal
/// quit after an external swap instead asks whether to keep blocking traffic.
struct SurgeNativeUpgrade: Sendable {
    let bundle: URL
    let pid: pid_t
    let from: String
    let target: String
    let channel: ReleaseChannel
    private let directory: URL
    private var cli: String { directory.appendingPathComponent("surge-cli").path }

    func cleanUp() {
        try? FileManager.default.removeItem(at: directory)
    }

    struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ message: String) { errorDescription = message }
    }

    static func supportsUpgrade(_ help: String) -> Bool {
        help.split { $0.isWhitespace || $0 == "," }.contains("unattended-upgrade")
    }

    static func reached(_ actual: String, target: String) -> Bool {
        guard let actual = Int(actual), let target = Int(target) else { return false }
        return actual >= target
    }

    static func reports(_ build: String, status: String) -> Bool {
        guard let first = status.split(separator: "\n").first else { return false }
        return first.hasPrefix("Surge ") && first.hasSuffix("(\(build))")
    }

    @MainActor
    private static func runningPID(at bundle: URL) throws -> pid_t? {
        let apps = NSRunningApplication.runningApplications(withBundleIdentifier: SurgeChannel.bundleID)
        guard apps.contains(where: { $0.bundleURL?.path == bundle.path }) else { return nil }
        guard apps.count == 1 else { throw Failure("Quit other copies of Surge before updating.") }
        return apps[0].processIdentifier
    }

    // Only absence of the capability permits the ordinary Sparkle path.
    // A failed probe or an uncertain handoff must never start a second install.
    static func prepare(_ result: UpdateResult) async throws -> Self? {
        let bundle = result.app.path
        guard let pid = try await runningPID(at: bundle),
              FileManager.default.fileExists(atPath: bundle.appendingPathComponent("Contents/Applications/surge-cli").path)
        else { return nil }
        guard let from = result.app.buildVersion, let target = result.remote?.versionSide.build,
              let old = Int(from), let new = Int(target), new > old else {
            throw Failure("Check for Surge updates again to confirm the target build.")
        }
        // A bundle swap can replace a previously verified executable while
        // the install waits for a permit. Run only our private, verified copy.
        let source = bundle.appendingPathComponent("Contents/Applications/surge-cli")
        guard source.resolvingSymlinksInPath().path == source.path else {
            throw Failure("Could not verify Surge’s signature.")
        }
        let fm = FileManager.default
        let directory = fm.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        let upgrade = Self(bundle: bundle, pid: pid, from: from, target: target,
                           channel: result.effectiveReleaseChannel, directory: directory)
        do {
            try fm.copyItem(atPath: source.path, toPath: upgrade.cli)
            try await upgrade.verify()
            let help = try await upgrade.query("-h")
            if supportsUpgrade(help) { return upgrade }
            upgrade.cleanUp()
            return nil
        } catch {
            upgrade.cleanUp()
            throw error
        }
    }

    private func verify() async throws {
        let failure = Failure("Could not verify Surge’s signature.")
        guard URL(fileURLWithPath: cli).resolvingSymlinksInPath().path == cli else { throw failure }
        for (file, id) in [(bundle.path, SurgeChannel.bundleID), (cli, "surge-cli")] {
            let requirement = "anchor apple generic and identifier \"\(id)\" and certificate leaf[subject.OU] = \"YCKFLA6N72\""
            let result = try await ChildProcess.run("/usr/bin/codesign",
                ["--verify", "--strict", "-R=" + requirement, file], onCancel: .terminateChild)
            guard result.terminationStatus == 0 else { throw failure }
        }
    }

    private func query(_ command: String) async throws -> String {
        let result = try await ChildProcess.run(cli, [command],
            environment: ProcessInfo.processInfo.childEnvironmentWithSystemProxy, standardError: .mergeIntoOutput,
            deadline: .init(terminateAfter: .seconds(5), killAfter: .seconds(7)), onCancel: .terminateChild)
        guard !result.timedOut, result.terminationStatus == 0 else {
            throw Failure("Could not check Surge’s update capability.")
        }
        return String(decoding: result.standardOutput, as: UTF8.self)
    }

    // The old Dashboard exits with Surge on 6.11. Restore it only after the new
    // controller answers, without activating another window or quitting Surge.
    private var dashboard: URL { bundle.appendingPathComponent("Contents/Applications/Surge Dashboard.app") }

    @MainActor private func dashboardPID() -> pid_t? {
        NSRunningApplication.runningApplications(withBundleIdentifier: "com.nssurge.surge-dashboard")
            .first { $0.bundleURL?.path == dashboard.path }?.processIdentifier
    }

    @MainActor func restoreDashboard(_ oldPID: pid_t) async -> Bool {
        if let old = NSRunningApplication(processIdentifier: oldPID),
           old.bundleIdentifier == "com.nssurge.surge-dashboard",
           old.bundleURL.map({ UpdatePolicy.runtimeBundlePath($0) }) == dashboard.path {
            old.terminate()
            for _ in 0..<150 where !old.isTerminated {
                try? await Task.sleep(for: .milliseconds(200))
            }
            guard old.isTerminated else { return false }
        }
        if dashboardPID() != nil { return true }
        return await AppRestarter.launchApp(dashboard, activates: false)
    }

    func run(stillAllowed: @MainActor @Sendable () -> Bool) async throws -> pid_t? {
        // The command cannot pin a build or override Surge's own channel.
        // Recheck after waiting for both permits.
        try await verify()
        guard try await Self.runningPID(at: bundle) == pid,
              InstalledBuild.read(at: bundle) == from,
              try await Self.reports(from, status: query("status")),
              SurgeChannel.resolveCurrent().channel == channel, await stillAllowed() else {
            throw Failure("Surge changed. Check for updates again.")
        }
        let journal = InstallJournal.current
        let dashboardPID = await dashboardPID()
        try await InstallCommit.run("Surge native upgrade") {
            let result = try await ChildProcess.run(cli, ["unattended-upgrade"],
                environment: ProcessInfo.processInfo.childEnvironmentWithSystemProxy,
                deadline: .init(terminateAfter: .seconds(600), killAfter: .seconds(605)),
                onCancel: .runToCompletion, onLaunch: { journal?.noteChild($0) })
            InstallCommit.handedOver()
            guard !result.timedOut, result.terminationStatus == 0 else {
                throw Failure("Surge could not complete its native update. Check Surge before retrying.")
            }
            // Exit zero can also mean no offer. Only trust the new copy after verifying it.
            for _ in 0..<90 {
                if let actual = InstalledBuild.read(at: bundle), Self.reached(actual, target: target),
                   let newPID = try await Self.runningPID(at: bundle), newPID != pid {
                    try await verify()
                    if let status = try? await query("status"), Self.reports(actual, status: status) {
                        return
                    }
                }
                try await Task.sleep(for: .seconds(1))
            }
            throw Failure("Could not confirm the new Surge build and restart.")
        }
        return dashboardPID
    }
}
