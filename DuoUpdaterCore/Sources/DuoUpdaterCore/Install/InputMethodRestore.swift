import Foundation
import Synchronization

extension InputMethodHandoff {
    /// ProcessInstallLock excludes other processes but intentionally lets
    /// local callers join. Never let a launch sweep inspect an in-flight
    /// restore, including the hidden stage of a missing bundle.
    struct RestoreClaim: Sendable {
        private static let active = Mutex(Set<String>())
        private let paths: [String]

        init?(_ targets: [URL]) {
            let keys = targets.map { NestedAppGuard.resolvedPath($0.path) }
            guard Self.active.withLock({ busy in
                guard busy.isDisjoint(with: keys) else { return false }
                busy.formUnion(keys)
                return true
            }) else { return nil }
            paths = keys
        }

        func release() { Self.active.withLock { $0.subtract(paths) } }
    }

    /// Unlike an update, a restore can be requested with no offer, including
    /// from the CLI. Only the GUI supplies a request to quit an observed app.
    struct Restore {
        let app: InstalledApp
        let target: URL
        let method: Method
        let bundleID: String
        let restoredBuild: String
        let restoredHash: String
        let missing: Bool
        let interrupted: Bool
        let originalContents: InputMethodDataBackup.PreparedRestore.Identity?
        let originalInfo: Data?
        let originalTeam: String?

        // A damaged installation may have lost its signature or plist.
        // An identifiable copy still has to be the expected stable release.
        static func permitsRepair(_ live: [String: Any], method: Method, id: String, team: String?) -> Bool {
            guard method == .qianwen else { return true }
            guard team == nil || team == method.team else { return false }
            return live.isEmpty || (live["CFBundleIdentifier"] as? String == id
                && live["CFBundleExecutable"] as? String == method.rawValue && method.validRelease(live))
        }

        // Contents and Info.plist can stay in place while another repair
        // replaces the executable. Even a newly identifiable vendor build
        // needs a fresh restore so its own signature can bind the backup.
        static func repairStillMatches(_ live: [String: Any], method: Method, id: String,
                                       originalTeam: String?, team: String?) -> Bool {
            originalTeam == team && permitsRepair(live, method: method, id: id, team: team)
        }

        init?(staged: URL, target: URL, request: Request?) throws {
            let info = SignatureVerifier.infoPlist(of: staged)
            guard let id = info["CFBundleIdentifier"] as? String, let method = Method(bundleID: id)
            else { return nil }
            let originalInfo = try? Data(contentsOf: target.appendingPathComponent("Contents/Info.plist"))
            let live = SignatureVerifier.infoPlist(of: target)
            let installed = request?.restoreTarget?.app ?? InstalledApp(
                name: method.rawValue, bundleID: id, shortVersion: live["CFBundleShortVersionString"] as? String,
                buildVersion: method.build(live), path: target, isMASApp: false, sparkleFeedURL: nil)
            guard !method.requiresStoppedCopy || isSystemCopy(target, method: method) else {
                throw InPlaceSwap.SwapError.invalidTarget("Restore this input method only at its system installation path.")
            }
            guard installed.path.path == target.path, installed.bundleID == id,
                  target.lastPathComponent == method.rawValue + ".app",
                  info["CFBundleExecutable"] as? String == method.rawValue,
                  let build = method.build(info), method.validRelease(info),
                  method != .doubao || info["CHANNEL_NAME"] == nil || info["CHANNEL_NAME"] as? String == "release",
                  try SignatureVerifier.teamIdentifier(at: staged) == method.team,
                  let hash = try SignatureVerifier.verifyCodeSignatureCapturingCdhash(appAt: staged)
            else { throw BackupStore.BackupError.backupCorrupted(target.lastPathComponent) }
            missing = InPlaceSwap.isAbsent(target)
            let team = request == nil ? try? SignatureVerifier.teamIdentifier(at: target) : nil
            interrupted = request == nil && (live.isEmpty || method.build(live) == nil || team == nil)
            // The privileged Baidu exchange requires an intact, identifiable
            // installed copy. It cannot place a missing app or repair its shell.
            guard method != .baidu || (!missing && !interrupted),
                  !interrupted || Self.permitsRepair(live, method: method, id: id, team: team) else {
                throw InPlaceSwap.SwapError.invalidTarget("The installed input method could not be verified. Check for updates again.")
            }
            originalContents = try InputMethodDataBackup.PreparedRestore.Identity.read(target.appendingPathComponent("Contents"))
            self.originalInfo = originalInfo
            originalTeam = team
            self.app = installed
            self.target = target
            self.method = method
            self.bundleID = id
            restoredBuild = build
            restoredHash = hash
        }

        func check() throws {
            let processes = NestedAppGuard.liveProcesses(includeUninspectable: true)
            // The verified path-scoped backup can repair a damaged or missing
            // copy. No quit authority. Refuse a concurrent repair or update.
            if interrupted {
                guard missing == InPlaceSwap.isAbsent(app.path),
                      try InputMethodDataBackup.PreparedRestore.Identity.read(app.path.appendingPathComponent("Contents")) == originalContents,
                      (try? Data(contentsOf: app.path.appendingPathComponent("Contents/Info.plist"))) == originalInfo else {
                    throw BackupStore.BackupError.backupChanged(app.name)
                }
                if method == .qianwen,
                   !Self.repairStillMatches(SignatureVerifier.infoPlist(of: app.path), method: method, id: bundleID,
                                            originalTeam: originalTeam, team: try? SignatureVerifier.teamIdentifier(at: app.path)) {
                    throw InPlaceSwap.SwapError.invalidTarget("The installed input method could not be verified. Check for updates again.")
                }
                if let error = processRefusal(for: app, processes: processes, beforeExchange: true) { throw error }
            } else if let error = refusal(for: app, processes: processes, beforeExchange: true) {
                throw error
            }
        }

        func apply(staged: URL, data: InputMethodDataBackup.PreparedRestore,
                   request: Request?) async throws {
            guard let claim = RestoreClaim([target]) else {
                throw InPlaceSwap.SwapError.invalidTarget("Input method recovery is in progress. Try again after it finishes.")
            }
            defer { claim.release() }
            do {
                if let result = request?.restoreTarget {
                    try await request?.quit(result, pinnedCdhash: restoredHash)
                }
                let originalCheck = InPlaceSwap.preExchangeCheck
                try await InstallCommit.run("input method restore") {
                    try await InPlaceSwap.$preExchangeCheck.withValue({
                        try originalCheck?()
                        try check()
                    }) {
                        if missing {
                            try await InPlaceSwap.placeBack(newApp: staged, at: target,
                                                           refuseElevationWithoutCheck: true, restoringData: data)
                        } else if method == .baidu {
                            _ = try await InPlaceSwap.replace(
                                newApp: staged, over: target,
                                stagedCheck: .init(text: BaiduContentsRotation.requirement, pinnedCdhash: restoredHash),
                                restoringData: data)
                        } else {
                            _ = try await InPlaceSwap.replace(newApp: staged, over: target,
                                                             refuseElevation: true, restoringData: data)
                        }
                    }
                    InstallJournal.resolveInterrupted(at: target)
                    await request?.restore(app, applied: true)
                }
            } catch {
                if !(error is InputMethodDataBackup.PreparedRestore.RecoveryRequired) {
                    await request?.restore(app, applied: false)
                }
                if error is AppMustQuitBeforeUpdate {
                    throw InPlaceSwap.SwapError.invalidTarget(
                        "Switch to another input source and quit \(app.name), its settings and its updater before restoring.")
                }
                throw error
            }
        }
    }
}
