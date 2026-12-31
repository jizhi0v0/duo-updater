import Darwin
import Foundation

/// Process policy for the GUI's opt-in handoff. A matching vendor archive is
/// still verified by VendorInstaller before the host may request any quit.
public enum InputMethodHandoff {
    enum Method: String, CaseIterable {
        case baidu = "BaiduIM"
        case doubao = "DoubaoIme"
        case weType = "WeType"
        case qianwen = "QianwenIME"

        init?(_ app: InstalledApp) {
            self.init(bundleID: app.bundleID)
        }

        init?(bundleID: String?) {
            switch bundleID {
            case com_baidu_inputmethod_BaiduIM.bundleID: self = .baidu
            case AppScanner.doubaoImeBundleID: self = .doubao
            case "com.tencent.inputmethod.wetype": self = .weType
            case "com.qianwen.inputmethod.desktopime": self = .qianwen
            default: return nil
            }
        }

        var executable: String { "Contents/MacOS/" + rawValue }
        var team: String {
            switch self {
            case .baidu: "738UU3Y57V"
            case .doubao: "96L78H6LMH"
            case .weType: "88L2Q4487U"
            case .qianwen: "8T9NQJXDU3"
            }
        }

        var archive: String? {
            switch self {
            case .baidu: com_baidu_inputmethod_BaiduIM.payloadPath
            case .doubao: "Contents/Resources/DoubaoIme.zip"
            case .weType: nil
            case .qianwen: "Contents/Resources/QianwenIME.zip"
            }
        }

        // Baidu and Qianwen have independent services. Never assume
        // that asking the input source to quit will also stop the service.
        var requiresStoppedCopy: Bool { self == .qianwen || self == .baidu }

        // A crash reporter or a system-managed Finder extension can outlive
        // the main app. Do not terminate either or excuse a different helper.
        var survivingHelper: String? {
            switch self {
            case .baidu, .qianwen: nil
            case .doubao:
                "Contents/Frameworks/Parfait.framework/Versions/A/Resources/parfait_crash_handler"
            case .weType:
                "Contents/PlugIns/WeTypeFinderSync.appex/Contents/MacOS/WeTypeFinderSync"
            }
        }

        func build(_ info: [String: Any]) -> String? {
            switch self {
            case .doubao: AppScanner.waveBuildVersionNumber(info)
            case .baidu, .weType, .qianwen: info["CFBundleVersion"] as? String
            }
        }

        func validRelease(_ info: [String: Any]) -> Bool {
            if self == .baidu {
                return com_baidu_inputmethod_BaiduIM.validVersion(
                    short: info["CFBundleShortVersionString"] as? String, build: build(info))
            }
            guard self == .qianwen else { return true }
            guard info["QianwenUpdateChannel"] as? String == "stable",
                  info["QianwenSubVersion"] as? String == "release",
                  let build = build(info), let short = info["CFBundleShortVersionString"] as? String
            else { return false }
            return Self.fourPartBuild(build) != nil && build.split(separator: ".").dropLast().joined(separator: ".") == short
        }

        // The fourth component distinguishes two builds with identical
        // marketing versions. Never compare a malformed build as a version.
        private static func fourPartBuild(_ value: String) -> [UInt64]? {
            let parts = value.split(separator: ".", omittingEmptySubsequences: false)
            guard parts.count == 4, parts.allSatisfy({ $0.utf8.allSatisfy { (48...57).contains($0) } })
            else { return nil }
            let numbers = parts.compactMap { UInt64($0) }
            return numbers.count == 4 ? numbers : nil
        }

        func advances(from current: String, to build: String) -> Bool {
            if self == .qianwen || self == .baidu {
                guard let from = Self.fourPartBuild(current), let to = Self.fourPartBuild(build) else { return false }
                return from.lexicographicallyPrecedes(to)
            }
            guard let from = UInt64(current), let to = UInt64(build) else { return false }
            return to > from
        }
    }

    /// A CLI install has no GUI request. A requested backup must still
    /// protect the shared data of a stopped-only input method.
    public static func requiresCompleteBackup(for app: InstalledApp) -> Bool {
        Method(app)?.requiresStoppedCopy == true
    }

    public static func supports(_ result: UpdateResult) -> Bool {
        guard result.hasUpdate, let method = Method(result.app),
              result.app.buildVersion != nil, let remote = result.remote, remote.sourceName == "Vendor",
              remote.vendorInstallerKind == (method == .qianwen ? .dmg : .zip), remote.installTrust == .developerID,
              remote.nestedArchivePath == method.archive else { return false }
        if method == .baidu {
            guard remote.downloadURL == com_baidu_inputmethod_BaiduIM.archiveURL,
                  remote.requiresExactPackageVersion, com_baidu_inputmethod_BaiduIM.isEligible(result.app),
                  let current = result.app.buildVersion, let next = remote.versionSide.build,
                  com_baidu_inputmethod_BaiduIM.validVersion(short: remote.versionSide.marketing, build: next),
                  method.advances(from: current, to: next) else { return false }
            return true
        }
        return supportsHandoff(result.app, method: method)
    }

    static func supportsHandoff(_ app: InstalledApp, method: Method) -> Bool {
        isSystemCopy(app.path, method: method)
    }

    static func isSystemCopy(_ path: URL, method: Method) -> Bool {
        let location = "/Library/Input Methods/\(method.rawValue).app"
        return path.path == location && NestedAppGuard.resolvedPath(location) == location
    }

    /// A vendor update can land during our download. Recheck the scanner's
    /// build (Wave for Doubao, CFBundleVersion otherwise) before quit and swap.
    static func matchesInstalledCopy(_ app: InstalledApp, info: [String: Any], team: String?) -> Bool {
        guard let method = Method(app), team == method.team, info["CFBundleIdentifier"] as? String == app.bundleID,
              info["CFBundleExecutable"] as? String == method.rawValue,
              let build = app.buildVersion, method.build(info) == build else { return false }
        switch method {
        case .doubao:
            return info["CHANNEL_NAME"] == nil || info["CHANNEL_NAME"] as? String == "release"
        case .baidu, .weType, .qianwen:
            return method.validRelease(info) && app.shortVersion != nil && info["CFBundleShortVersionString"] as? String == app.shortVersion
        }
    }

    // Read the actual copy that would be published. The restore requirement
    // checks the signer, but only strict verification checks sealed resources.
    static func restorableBackup(at staged: URL, for app: InstalledApp) -> Bool {
        do {
            try BackupStore.verifyRestoreAuthenticity(staged: staged, over: app.path)
            guard try SignatureVerifier.verifyCodeSignatureCapturingCdhash(appAt: staged) != nil else { return false }
            return matchesInstalledCopy(app, info: SignatureVerifier.infoPlist(of: staged),
                                        team: try SignatureVerifier.teamIdentifier(at: staged))
        } catch {
            return false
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
            guard let relative = NestedAppGuard.relativePath(process.path, under: prefix) else {
                if method.requiresStoppedCopy, process.userID == nil || process.userID == geteuid(),
                   isOtherWriter(process, method: method) { return refusal }
                continue
            }
            guard process.executablePath != nil, process.userID == geteuid(),
                  process.startedAt != nil else { return refusal }
            if relative == method.survivingHelper { continue }
            guard !method.requiresStoppedCopy, !beforeExchange, !sawMain, relative == method.executable else { return refusal }
            sawMain = true
        }
        return nil
    }

    // Other installations write the same user dictionary. Check the outer
    // bundle, including a renamed copy containing a nested service. A name
    // alone is not authority to quit (or to block an unrelated application).
    private static func isOtherWriter(_ process: NestedAppGuard.RunningProcess, method: Method) -> Bool {
        let path = process.path
        let baiduHelper = method == .baidu && (path.hasSuffix(".app/Contents/baiduService")
            || path.hasSuffix(".app/Contents/Resources/enableInput"))
        guard baiduHelper || path.contains("/Library/Input Methods/") || path.contains("/" + method.rawValue)
        else { return false }
        // An unlinked executable can keep writing after its bundle disappeared
        // or was replaced. Only the saved launch path describes that image.
        // Match the shipped layout under any outer app name, for refusal only.
        if process.executablePath == nil, path.hasPrefix("/") {
            if method == .baidu {
                return baiduHelper || path.hasSuffix(".app/Contents/MacOS/BaiduIM")
            }
            let service = ".app/Contents/Helpers/QianwenIMEService.app/Contents/"
            if path.hasSuffix(".app/Contents/MacOS/QianwenIME")
                || path.hasSuffix(".app/Contents/Helpers/QianwenIMEUpdater")
                || path.hasSuffix(".app/Contents/Helpers/QianwenIMERelaunch")
                || path.hasSuffix(".app/Contents/Helpers/QianwenIMEAtomicSwap")
                || path.hasSuffix(service + "MacOS/QianwenIMEService")
                || path.hasSuffix(service + "Library/LoginItems/QianwenIMELoginHelper.app/Contents/MacOS/QianwenIMELoginHelper") {
                return true
            }
        }
        var remaining = path[...]
        while let boundary = remaining.range(of: ".app/Contents/", options: .backwards) {
            let root = URL(fileURLWithPath: String(remaining[..<boundary.lowerBound]) + ".app")
            let info = SignatureVerifier.infoPlist(of: root)
            if Method(bundleID: info["CFBundleIdentifier"] as? String) == method { return true }
            remaining = remaining[..<boundary.lowerBound]
        }
        return false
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
