import Darwin
import Foundation

/// Process policy for the GUI's opt-in handoff. A matching vendor archive is
/// still verified by VendorInstaller before the host may request any quit.
public enum InputMethodHandoff {
    enum Method: String, CaseIterable {
        case doubao = "DoubaoIme"
        case weType = "WeType"

        init?(_ app: InstalledApp) {
            self.init(bundleID: app.bundleID)
        }

        init?(bundleID: String?) {
            switch bundleID {
            case AppScanner.doubaoImeBundleID: self = .doubao
            case "com.tencent.inputmethod.wetype": self = .weType
            default: return nil
            }
        }

        var executable: String { "Contents/MacOS/" + rawValue }
        var team: String { self == .doubao ? "96L78H6LMH" : "88L2Q4487U" }
        var archive: String? { self == .doubao ? "Contents/Resources/DoubaoIme.zip" : nil }

        // A crash reporter or a system-managed Finder extension can outlive
        // the main app. Do not terminate either or excuse a different helper.
        var survivingHelper: String {
            switch self {
            case .doubao:
                "Contents/Frameworks/Parfait.framework/Versions/A/Resources/parfait_crash_handler"
            case .weType:
                "Contents/PlugIns/WeTypeFinderSync.appex/Contents/MacOS/WeTypeFinderSync"
            }
        }

        func build(_ info: [String: Any]) -> String? {
            switch self {
            case .doubao: AppScanner.waveBuildVersionNumber(info)
            case .weType: info["CFBundleVersion"] as? String
            }
        }
    }

    public static func supports(_ result: UpdateResult) -> Bool {
        guard result.hasUpdate, let method = Method(result.app),
              result.app.buildVersion != nil, let remote = result.remote, remote.sourceName == "Vendor",
              remote.vendorInstallerKind == .zip, remote.installTrust == .developerID,
              remote.nestedArchivePath == method.archive else { return false }
        return supportsHandoff(result.app, method: method)
    }

    static func supportsHandoff(_ app: InstalledApp, method: Method) -> Bool {
        let location = "/Library/Input Methods/\(method.rawValue).app"
        return app.path.path == location && NestedAppGuard.resolvedPath(location) == location
    }

    /// A vendor update can land during our download. Recheck the scanner's
    /// build (Wave for Doubao, CFBundleVersion for WeType) before quit and swap.
    static func matchesInstalledCopy(_ app: InstalledApp, info: [String: Any], team: String?) -> Bool {
        guard let method = Method(app), team == method.team, info["CFBundleIdentifier"] as? String == app.bundleID,
              info["CFBundleExecutable"] as? String == method.rawValue,
              let build = app.buildVersion, method.build(info) == build else { return false }
        switch method {
        case .doubao:
            return info["CHANNEL_NAME"] == nil || info["CHANNEL_NAME"] as? String == "release"
        case .weType:
            return app.shortVersion != nil && info["CFBundleShortVersionString"] as? String == app.shortVersion
        }
    }

    public static func refusal(
        for result: UpdateResult, processes: [NestedAppGuard.RunningProcess], beforeExchange: Bool
    ) -> (any LocalizedError)? {
        guard supports(result) else { return nil }
        return refusal(for: result.app, processes: processes, beforeExchange: beforeExchange)
    }

    static func refusal(
        for app: InstalledApp, processes: [NestedAppGuard.RunningProcess], beforeExchange: Bool
    ) -> (any LocalizedError)? {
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
    /// to quit or proceed while it or a vendor updater is running.
    static func processRefusal(
        for app: InstalledApp, processes: [NestedAppGuard.RunningProcess], beforeExchange: Bool
    ) -> (any LocalizedError)? {
        guard !processes.isEmpty, !processes.contains(where: { $0.pid == 0 }) else {
            return InPlaceSwap.SwapError.invalidTarget("Running processes could not be checked completely.")
        }
        let prefix = NestedAppGuard.resolvedPath(app.path.path) + "/"
        let refusal = AppMustQuitBeforeUpdate(appName: app.name)
        guard let method = Method(app) else { return refusal }
        var sawMain = false
        for process in processes {
            guard let relative = NestedAppGuard.relativePath(process.path, under: prefix) else { continue }
            guard process.executablePath != nil, process.userID == geteuid(),
                  process.startedAt != nil else { return refusal }
            if relative == method.survivingHelper { continue }
            guard !beforeExchange, !sawMain, relative == method.executable else { return refusal }
            sawMain = true
        }
        return nil
    }

    /// Pass the same snapshot used for refusal. Never authorize a quit by
    /// bundle identifier or a launch path retained after an unlink.
    public static func mainProcess(
        for result: UpdateResult, processes: [NestedAppGuard.RunningProcess]
    ) -> NestedAppGuard.RunningProcess? {
        guard supports(result) else { return nil }
        return mainProcess(for: result.app, processes: processes)
    }

    static func mainProcess(
        for app: InstalledApp, processes: [NestedAppGuard.RunningProcess]
    ) -> NestedAppGuard.RunningProcess? {
        guard let method = Method(app), supportsHandoff(app, method: method),
              processRefusal(for: app, processes: processes, beforeExchange: false) == nil
        else { return nil }
        let main = app.path.path + "/" + method.executable
        return processes.first { $0.path == main }
    }
}
