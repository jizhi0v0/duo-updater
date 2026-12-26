import Darwin
import Foundation

/// Process policy for the GUI's opt-in handoff. A matching vendor archive is
/// still verified by VendorInstaller before the host may request any quit.
public enum InputMethodHandoff {
    private static let executable = "Contents/MacOS/DoubaoIme"
    private static let reporter = "Contents/Frameworks/Parfait.framework/Versions/A/Resources/parfait_crash_handler"

    public static func supports(_ result: UpdateResult) -> Bool {
        guard result.hasUpdate, result.app.bundleID == AppScanner.doubaoImeBundleID,
              result.app.buildVersion != nil, let remote = result.remote, remote.sourceName == "Vendor",
              remote.vendorInstallerKind == .zip, remote.installTrust == .developerID,
              remote.nestedArchivePath == "Contents/Resources/DoubaoIme.zip" else { return false }
        let location = "/Library/Input Methods/DoubaoIme.app"
        return result.app.path.path == location && NestedAppGuard.resolvedPath(location) == location
    }

    /// A vendor update can land during our download. Compare the scanner's
    /// build, not CFBundleVersion (always 1), before quitting and at exchange.
    static func matchesInstalledCopy(_ app: InstalledApp, info: [String: Any], team: String?) -> Bool {
        guard team == "96L78H6LMH", info["CFBundleIdentifier"] as? String == app.bundleID,
              info["CFBundleExecutable"] as? String == "DoubaoIme",
              info["CHANNEL_NAME"] == nil || info["CHANNEL_NAME"] as? String == "release",
              let build = app.buildVersion, AppScanner.waveBuildVersionNumber(info) == build
        else { return false }
        return true
    }

    public static func refusal(
        for result: UpdateResult, processes: [NestedAppGuard.RunningProcess], beforeExchange: Bool
    ) -> (any LocalizedError)? {
        guard supports(result) else { return nil }
        let app = result.app
        if let error = processRefusal(for: app, processes: processes, beforeExchange: beforeExchange) {
            return error
        }
        guard matchesInstalledCopy(app, info: SignatureVerifier.infoPlist(of: app.path),
                                   team: try? SignatureVerifier.teamIdentifier(at: app.path)) else {
            return InPlaceSwap.SwapError.invalidTarget("The installed input method could not be verified. Check for updates again.")
        }
        return nil
    }

    /// Settings is a separate app that can write preferences. Do not ask it
    /// to quit. Only the main app's crash reporter can outlive a clean quit
    /// (also observed during the vendor's own update).
    static func processRefusal(
        for app: InstalledApp, processes: [NestedAppGuard.RunningProcess], beforeExchange: Bool
    ) -> (any LocalizedError)? {
        guard !processes.isEmpty, !processes.contains(where: { $0.pid == 0 }) else {
            return InPlaceSwap.SwapError.invalidTarget("Running processes could not be checked completely.")
        }
        let prefix = NestedAppGuard.resolvedPath(app.path.path) + "/"
        let refusal = AppMustQuitBeforeUpdate(appName: app.name)
        var sawMain = false
        for process in processes {
            guard let relative = NestedAppGuard.relativePath(process.path, under: prefix) else { continue }
            guard process.executablePath != nil, process.userID == geteuid(),
                  process.startedAt != nil else { return refusal }
            if relative == reporter { continue }
            guard !beforeExchange, !sawMain, relative == executable else { return refusal }
            sawMain = true
        }
        return nil
    }

    /// Pass the same snapshot used for refusal. Never authorize a quit by
    /// bundle identifier or a launch path retained after an unlink.
    public static func mainProcess(
        for result: UpdateResult, processes: [NestedAppGuard.RunningProcess]
    ) -> NestedAppGuard.RunningProcess? {
        guard supports(result), processRefusal(for: result.app, processes: processes, beforeExchange: false) == nil
        else { return nil }
        let main = NestedAppGuard.resolvedPath(result.app.path.path) + "/" + executable
        return processes.first { $0.path == main }
    }
}
