import AppKit

extension InputMethodHandoff {
    // Only an interactive update with the user's relaunch permission may
    // initiate a quit here. Automatic installs own their own quit and reopen.
    @TaskLocal static var request: Request?
    static var enabled: Bool { request != nil }

    @MainActor public final class Request {
        private let original: NSRunningApplication?
        private let permits: @MainActor @Sendable () -> Bool
        public private(set) var needsManualRecovery = false
        nonisolated let mayQuit: Bool
        private var recoveryHashes: (old: String, new: String)?

        nonisolated let restoreTarget: UpdateResult?

        public convenience init?(for result: UpdateResult, observed: [pid_t],
                                 permits: @escaping @MainActor @Sendable () -> Bool) {
            guard supports(result) else { return nil }
            self.init(result, restoring: false, observed: observed, permits: permits)
        }

        // Restore has no remote offer. The store verifies the selected backup
        // and its signer before this request may act on the observed instance.
        public convenience init?(restoring result: UpdateResult, observed: @autoclosure () -> [pid_t],
                                 permits: @escaping @MainActor @Sendable () -> Bool) {
            guard let method = Method(result.app), supportsHandoff(result.app, method: method),
                  result.app.buildVersion != nil else { return nil }
            self.init(result, restoring: true, observed: observed(), permits: permits)
        }

        private init?(_ result: UpdateResult, restoring: Bool, observed: [pid_t],
                      permits: @escaping @MainActor @Sendable () -> Bool) {
            guard !AutomaticInstall.active else { return nil }
            restoreTarget = restoring ? result : nil
            // Even a stopped input method can start during the download. Keep
            // the final guard armed without granting permission to quit it.
            original = Method(result.app)?.requiresStoppedCopy == false && observed.count == 1 && permits()
                ? NSRunningApplication(processIdentifier: observed[0]) : nil
            mayQuit = original != nil
            self.permits = permits
        }

        func quit(_ result: UpdateResult, pinnedCdhash: String?) async throws {
            let refusal = AppMustQuitBeforeUpdate(appName: result.app.name)
            guard let original, !original.isTerminated else { return }
            guard original.bundleIdentifier == result.app.bundleID,
                  AppRestarter.matchesBundlePath(original.bundleURL,
                      target: UpdatePolicy.runtimeBundlePath(result.app.path)) else { throw refusal }
            guard !(await OpenConfirmationHold.isHeld([original])) else { throw refusal }
            guard let new = pinnedCdhash else { throw refusal }
            let (main, old) = try await offCooperativePool {
                guard let old = try SignatureVerifier.verifyCodeSignatureCapturingCdhash(appAt: result.app.path)
                else { throw refusal }
                let processes = NestedAppGuard.liveProcesses(includeUninspectable: true)
                if let error = InputMethodHandoff.refusal(for: result.app, processes: processes, beforeExchange: false) {
                    throw error
                }
                return (mainProcess(for: result.app, processes: processes), old)
            }
            try Task.checkCancellation()
            guard !original.isTerminated else { return }
            guard permits(), let main, main.pid == original.processIdentifier,
                  original.bundleIdentifier == result.app.bundleID,
                  original.executableURL?.resolvingSymlinksInPath().path == main.executablePath else { throw refusal }
            // A journal parent may have changed while copying the snapshot or
            // checking the signature. Recheck after the last suspension, before
            // asking the running app to quit. Publication checks again on exit.
            if let restoreTarget {
                guard let method = Method(restoreTarget.app) else { throw refusal }
                try InputMethodDataBackup.checkJournalAvailability(method)
            }
            guard original.terminate() else { throw refusal }
            // Wait through cancellation so the caller knows who must reopen it.
            let exited = await Task {
                for _ in 0..<150 {
                    if original.isTerminated { return true }
                    // cancel-ok: bounded wait in an independent task
                    try? await Task.sleep(for: .milliseconds(100))
                }
                return original.isTerminated
            }.value
            recoveryHashes = (old, new)
            try Task.checkCancellation()
            guard exited else { throw refusal }
        }

        // Run after the apply permit is released, including on cancellation.
        // Never launch a path rejected by the exchange without revalidating it.
        func restore(_ app: InstalledApp, applied: Bool) async {
            guard let hashes = recoveryHashes else { return }
            recoveryHashes = nil
            let expected = applied ? hashes.new : hashes.old
            needsManualRecovery = await Task {
                // A quit can finish after the initial wait. The apply permit
                // is already available to other installs during this grace period.
                if let original, !original.isTerminated {
                    for _ in 0..<90 {
                        // cancel-ok: independent task with a bounded wait
                        try? await Task.sleep(for: .seconds(1))
                        if original.isTerminated { break }
                    }
                    guard original.isTerminated else { return true }
                }
                let verified = try? await offCooperativePool {
                    try SignatureVerifier.verifyCodeSignatureCapturingCdhash(appAt: app.path)
                }
                guard verified == expected else { return true }
                guard !startsOnDemand(app, applied: applied) else { return false }
                guard AppRestarter.runningInstances(of: app).isEmpty else { return false }
                return !(await AppRestarter.launchApp(app.path, activates: false))
            }.value
        }
    }

    // Even when WeType is selected, macOS may start it only when focus
    // returns to an editor. Opening it ourselves has left it without candidates.
    // A failed exchange still restores the verified old copy.
    static func startsOnDemand(_ app: InstalledApp, applied: Bool) -> Bool {
        applied && Method(app) == .weType
    }

    public static func backupPermitsInstall(_ outcome: InstallCoordinator.BackupOutcome, for app: InstalledApp) -> Bool {
        switch outcome {
        case .saved, .savedWithoutRuntimeState: true
        // A retry keeps the earlier recovery point. It cannot stand in for
        // a requested snapshot of the current Qianwen dictionary and settings.
        case .skippedForEarlierInstall(.interrupted): !requiresCompleteBackup(for: app)
        default: false
        }
    }

    static func checkPayload(_ info: [String: Any], for result: UpdateResult) throws {
        guard let method = Method(result.app), let remote = result.remote else { throw AppMustQuitBeforeUpdate(appName: result.app.name) }
        let received = VersionSide(marketing: info["CFBundleShortVersionString"] as? String,
                                   build: method.build(info))
        let expected = remote.versionSide
        guard info["CFBundleIdentifier"] as? String == result.app.bundleID,
              info["CFBundleExecutable"] as? String == method.rawValue,
              method != .doubao || info["CHANNEL_NAME"] as? String == "release",
              method == .doubao || expected.marketing != nil, method.validRelease(info),
              let build = received.build, build == expected.build,
              let current = result.app.buildVersion, method.advances(from: current, to: build),
              expected.marketing == nil || expected.marketing == received.marketing else {
            throw VendorInstaller.InstallError.packageVersionMismatch(expected: expected, downloaded: received)
        }
    }
}
