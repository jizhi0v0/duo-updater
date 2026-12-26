
// Appended to the exported InputMethodTransition.swift, never the shipping module.
extension InputMethodHandoff {
    public static func hasQuitAuthority(_ request: Request) -> Bool { request.mayQuit }

    public static func permitsExchange(_ app: InstalledApp, _ snapshot: [NestedAppGuard.RunningProcess]) -> Bool {
        processRefusal(for: app, processes: snapshot, beforeExchange: true) == nil
    }

    @MainActor public static func checkVendorFixture(_ result: UpdateResult) async throws -> Bool {
        var info: [String: Any] = ["CFBundleIdentifier": "com.bytedance.inputmethod.doubaoime",
                                   "CFBundleExecutable": "DoubaoIme", "CHANNEL_NAME": "release",
                                   "CFBundleVersion": "1", "CFBundleShortVersionString": "1.0.2",
                                   "Wave Build Version Number": 1000207]
        let team = "96L78H6LMH"
        guard matchesInstalledCopy(result.app, info: info, team: team),
              !matchesInstalledCopy(result.app, info: info, team: "OTHER") else { return false }
        info["CFBundleShortVersionString"] = "1.2.1"
        info["Wave Build Version Number"] = "1020102"
        guard !matchesInstalledCopy(result.app, info: info, team: team) else { return false }
        try checkPayload(info, for: result)
        for (key, value) in [("Wave Build Version Number", "1020103"), ("CHANNEL_NAME", "beta"),
                             ("CFBundleShortVersionString", "1.0.2"), ("CFBundleExecutable", "Other")] {
            var changed = info
            changed[key] = value
            do {
                try checkPayload(changed, for: result)
                return false
            } catch VendorInstaller.InstallError.packageVersionMismatch { }
        }

        // Even a signed app must be refused if it is not the artifact whose
        // signature the installer pinned. Use our own signature and a nonexistent
        // target in the isolated state directory, never a live input method.
        let url = Bundle.main.bundleURL
        guard try SignatureVerifier.verifyCodeSignatureCapturingCdhash(appAt: url) != nil,
              let plan = Request(for: result, observed: [], permits: { false }) else { return false }
        let target = DuoStateDirectory.base.appendingPathComponent("Absent.app")
        let app = InstalledApp(name: "Absent", bundleID: result.app.bundleID, shortVersion: "1.0.2",
                               buildVersion: "1000207", path: target, isMASApp: false, sparkleFeedURL: nil)
        let fixture = UpdateResult(app: app, remote: result.remote, status: result.status)
        do {
            try await $request.withValue(plan) {
                try await VendorInstaller().installApp(url, over: fixture,
                    stagedCheck: .init(text: "never", pinnedCdhash: "wrong"), refuseElevation: true)
            }
            return false
        } catch InPlaceSwap.SwapError.invalidTarget(let reason) {
            return reason.contains("input method download") && !FileManager.default.fileExists(atPath: target.path)
        }
    }
}

extension InputMethodHandoff.Request {
    public static func checkRecoveryFixture(_ result: UpdateResult) async throws -> Bool {
        // The already-running signed probe is the entire recovery fixture.
        // Neither a real installed input method nor its original PID is used.
        let url = Bundle.main.bundleURL
        let app = InstalledApp(name: "Acceptance", bundleID: Bundle.main.bundleIdentifier,
                               shortVersion: "1", buildVersion: "1", path: url,
                               isMASApp: false, sparkleFeedURL: nil)
        guard let pin = try SignatureVerifier.verifyCodeSignatureCapturingCdhash(appAt: url),
              AppRestarter.runningInstances(of: app).contains(where: { $0.processIdentifier == getpid() })
        else { return false }
        for applied in [false, true] {
            for valid in [false, true] {
                guard let plan = Self(for: result, observed: [], permits: { false }) else { return false }
                // Seed exactly the state left by an accepted quit. Cancellation
                // must not skip validation, even when a process is already back.
                plan.recoveryHashes = applied == valid ? ("different", pin) : (pin, "different")
                let recovered = await Task { @MainActor in
                    withUnsafeCurrentTask { $0?.cancel() }
                    await plan.restore(app, applied: applied)
                    return Task.isCancelled && plan.recoveryHashes == nil && plan.needsManualRecovery == !valid
                }.value
                guard recovered else { return false }
            }
        }
        return true
    }
}
