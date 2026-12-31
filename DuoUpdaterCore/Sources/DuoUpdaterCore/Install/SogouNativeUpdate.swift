#if os(macOS)
import AppKit
import Security

/// A user gesture in the GUI only. Never an install plan or a download URL.
public struct SogouNativeUpdate: Sendable, Equatable {
    static let bundle = URL(fileURLWithPath: "/Library/Input Methods/SogouInput.app", isDirectory: true)
    static let input = "MacOS/SogouInput"
    static let service = "SogouServices"
    static let manager = "SogouTaskManager.app/Contents/MacOS/SogouTaskManager"
    let installed: String
    let target: String

    public init?(_ row: UpdateResult) {
        let page = com_sogou_inputmethod_sogou.downloadPage
        guard row.app.bundleID == com_sogou_inputmethod_sogou.bundleID,
              row.app.path.isFileURL, row.app.path.path == Self.bundle.path, !row.app.isMASApp,
              let remote = row.remote, remote.sourceName == VendorProbeSource.sourceName,
              remote.requiresManualInstaller, remote.vendorInstallerKind == nil,
              remote.downloadURL == page, remote.pageURL == page,
              let old = row.app.shortVersion, let new = remote.shortVersion,
              old.wholeMatch(of: /6\.2[2-5]\.[0-9]+\.[0-9]+/) != nil,
              new.wholeMatch(of: /6\.[0-9]+\.[0-9]+\.[0-9]+/) != nil,
              row.app.buildVersion == old.split(separator: ".").last.map(String.init),
              old.compare(new, options: .numeric) == .orderedAscending,
              row.status == .updateAvailable(latest: new) else { return nil }
        installed = old
        target = new
    }

    private static func signed(_ url: URL, identifier: String) -> Bool {
        var code: SecStaticCode?
        var requirement: SecRequirement?
        let rule = "anchor apple generic and certificate leaf[subject.OU] = \"DFD88F82SU\" and identifier \"\(identifier)\""
        // The official updater writes its order, reports and dictionaries inside Contents.
        let flags = SecCSFlags(rawValue: kSecCSDoNotValidateResources)
        guard SecRequirementCreateWithString(rule as CFString, [], &requirement) == errSecSuccess,
              let requirement, SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess,
              let code else { return false }
        return SecStaticCodeCheckValidity(code, flags, requirement) == errSecSuccess
    }

    static func matchesDisk(_ version: String) -> Bool {
        let contents = bundle.appendingPathComponent("Contents")
        let local = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Input Methods/SogouInput.app")
        guard !FileManager.default.fileExists(atPath: local.path),
              [input, service, manager, "Info.plist"].allSatisfy({
                  let file = contents.appendingPathComponent($0)
                  return CLIToolProcesses.realpath(file.path) == file.path
              }) else { return false }
        let info = SignatureVerifier.infoPlist(of: bundle)
        return info["CFBundleIdentifier"] as? String == com_sogou_inputmethod_sogou.bundleID
            && info["CFBundleExecutable"] as? String == "SogouInput"
            && info["CFBundleShortVersionString"] as? String == version
            && info["CFBundleVersion"] as? String == version.split(separator: ".").last.map(String.init)
            && signed(bundle, identifier: com_sogou_inputmethod_sogou.bundleID)
            && signed(contents.appendingPathComponent(service), identifier: service)
            && signed(contents.appendingPathComponent("SogouTaskManager.app"), identifier: "com.sogou.SogouTaskManager")
    }

    // The notification isn't addressed to a PID. Reject competing receivers and
    // mapped copies left behind by an earlier Contents rotation.
    static func receivers(_ processes: [NestedAppGuard.RunningProcess],
                          matches: (pid_t, String) -> Bool) -> [String: pid_t]? {
        var result: [String: pid_t] = [:]
        let roles = ["SogouInput": input, "SogouServices": service, "SogouTaskManager": manager]
        for process in processes {
            guard let path = process.executablePath ?? process.launchedPath,
                  let name = path.split(separator: "/").last, let role = roles[String(name)] else { continue }
            guard process.userID == getuid(), path == bundle.path + "/Contents/" + role, result[role] == nil,
                  matches(process.pid, path) else { return nil }
            result[role] = process.pid
        }
        return result
    }

    private static func live() -> [String: pid_t]? {
        let processes = NestedAppGuard.liveProcesses()
        guard !processes.isEmpty else { return nil }
        return receivers(processes) { pid, path in
            guard let mapped = CLIToolProcesses.mappedFile(of: pid, path: path) else { return false }
            return mapped == CLIToolProcesses.fileID(path)
        }
    }

    public func available() async -> Bool {
        Self.matchesDisk(installed) && Self.live() != nil
    }

    @MainActor private static func launch() async throws {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        _ = try await NSWorkspace.shared.openApplication(at: bundle, configuration: configuration)
    }

    /// Deliberately detached from the lifetime of either window by the caller.
    public func perform(progress: @escaping @MainActor @Sendable (InstallStage) -> Void) async throws -> Bool {
        guard Self.matchesDisk(installed), let initial = Self.live() else { return false }
        if initial[Self.input] == nil { try await Self.launch() }
        for _ in 0..<40 {
            try await Task.sleep(for: .milliseconds(250))
            guard let running = Self.live() else { return false }
            guard running[Self.input] != nil, running[Self.service] != nil else { continue }
            guard Self.matchesDisk(installed), Self.live() == running else { return false }
            let priorStage = stagingID
            let start = Date()
            DistributedNotificationCenter.default().postNotificationName(
                Notification.Name("kSogouNotifyRemoteVersion"), object: nil, userInfo: nil, deliverImmediately: true)
            return try await observe(since: start, priorStage: priorStage, previous: Set(running.values), progress: progress)
        }
        return false
    }

    private var stagingID: CLIToolProcesses.FileID? {
        CLIToolProcesses.fileID(Self.bundle.path + "/Contents" + target)
    }

    private func observe(since start: Date, priorStage: CLIToolProcesses.FileID?, previous: Set<pid_t>,
                         progress: @escaping @MainActor @Sendable (InstallStage) -> Void) async throws -> Bool {
        let folder = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Sogou/InputMethod")
        let deadline = ContinuousClock.now + .seconds(600)
        var download: URL?
        var total: Int64?
        var lastStage: InstallStage = .checking
        while ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(350))
            let switched = SignatureVerifier.infoPlist(of: Self.bundle)["CFBundleShortVersionString"] as? String == target
            let stage = stagingID
            var next: InstallStage = .checking
            if switched || (stage != nil && stage != priorStage) {
                next = .installing
            } else {
                if download == nil, CLIToolProcesses.realpath(folder.path) == folder.path,
                   let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path),
                   let name = names.first(where: {
                       package(for: $0) != nil && Self.bytes(folder.appendingPathComponent($0), since: start) != nil
                   }), let package = package(for: name) {
                    download = folder.appendingPathComponent(name)
                    total = await Self.length(package)
                }
                if let file = download, let size = Self.bytes(file, since: start) {
                    if let total, size < total { next = .downloading(fraction: Double(size) / Double(total)) }
                } else {
                    // Removal also happens after interrupted transfers.
                    download = nil
                }
            }
            if next != lastStage {
                await progress(next)
                lastStage = next
            }
            guard switched,
                  Self.matchesDisk(target), let current = Self.live(), current[Self.service] != nil,
                  previous.isDisjoint(with: current.values), previous.allSatisfy({ kill($0, 0) == -1 && errno == ESRCH })
            else { continue }
            // A sample may have crossed the deadline during sleep or verification.
            return ContinuousClock.now < deadline
        }
        return false
    }

    private static func bytes(_ url: URL, since start: Date) -> Int64? {
        var file = stat()
        guard lstat(url.path, &file) == 0, file.st_mode & S_IFMT == S_IFREG,
              Double(file.st_mtimespec.tv_sec) + Double(file.st_mtimespec.tv_nsec) / 1e9 >= start.timeIntervalSince1970 else { return nil }
        return file.st_size
    }

    func package(for name: String) -> URL? {
        guard name.hasPrefix("autosetup" + target + "_"),
              name.wholeMatch(of: /autosetup[0-9.]+_V[0-9]+_[0-9]{8}_[0-9]{6}\.zip\.tmp/) != nil else { return nil }
        return URL(string: "https://pro.cdn.ime.sogou.com/" + name.dropLast(4))
    }

    private final class NoRedirect: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }

    private static func length(_ url: URL) async -> Int64? {
        var request = URLRequest(url: url, timeoutInterval: 3)
        request.httpMethod = "HEAD"
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        guard let (_, response) = try? await session.data(for: request, delegate: NoRedirect()),
              (response as? HTTPURLResponse)?.statusCode == 200, response.expectedContentLength > 0 else { return nil }
        return response.expectedContentLength
    }
}
#endif
