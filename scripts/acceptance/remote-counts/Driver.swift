
// Compiled at the end of RemoteLinuxWorkbench.swift in the acceptance app only.
import AppKit

private extension RemoteLinuxWorkbenchModel {
    func beginRefresh(_ device: Device) {
        results[device.id]?.prepare([.legacy], operations: [.list, .check])
    }

    func loadSample(_ device: Device, round: Int, installed: Int, candidates: Int,
                    unresolved: Int, listDate: Date, checkDate: Date) throws {
        devices = [device]
        var state = results[device.id] ?? DeviceState()
        guard let build = try manifest.get().builds.first else { throw CountFailure("No bundled CLI") }
        state.cli = RemoteCLIRecord(status: .verified(build))
        state.prepare([.legacy], operations: [.list, .check])
        for operation in [LinuxPackageOperation.list, .check] {
            let snapshot = LinuxPackageSnapshot.countSample(
                operation: operation, count: operation == .list ? installed : candidates,
                unresolved: unresolved, receivedAt: operation == .list ? listDate : checkDate)
            state.sources["apt"]?.receive(operation, round: round, outcome: .success(snapshot))
        }
        state.finish()
        results[device.id] = state
        rebuildPackages()
    }
}

private extension RemoteGroupWarnings {
    func countWarning(_ state: RemoteLinuxWorkbenchModel.SourceState) -> String? {
        incompleteMessage(state)
    }
}

private struct CountFailure: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
}

@main @MainActor
private enum CountAcceptance {
    // A new process per language also switches Foundation's String(localized:)
    // in the warning popover, which SwiftUI's environment locale cannot do.
    static func main() {
        do {
            if CommandLine.arguments.count > 1 {
                try run(CommandLine.arguments[1])
                return
            }
            var failed = false
            for (language, locale) in [("en", "en_US"), ("zh-Hans", "zh_CN")] {
                if try !launch(language, locale: locale) { failed = true }
            }
            if failed { exit(1) }
        } catch {
            FileHandle.standardError.write(Data("Remote counts: \(error)\n".utf8))
            exit(1)
        }
    }

    // The supervisor unpacks into a fresh working directory on each machine.
    // Keep all fixture data there so its timeout cleanup covers the children.
    private static func home(_ language: String) -> String {
        FileManager.default.currentDirectoryPath + "/Home-" + language
    }

    private static func launch(_ language: String, locale: String) throws -> Bool {
        guard let executable = Bundle.main.executableURL?.path else { throw CountFailure("No executable") }
        let directory = home(language)
        let files = FileManager.default
        try files.createDirectory(atPath: directory, withIntermediateDirectories: false,
                                  attributes: [.posixPermissions: 0o700])
        let result = Result { () throws -> Bool in
            try files.createDirectory(atPath: directory + "/State", withIntermediateDirectories: false)
            // Inherit the supervisor's process group for timeout cancellation.
            let arguments = [executable, language, "-AppleLanguages", "(\(language))",
                             "-AppleLocale", locale, "-ApplePersistenceIgnoreState", "YES"]
            let environment = ["HOME=" + directory, "CFFIXED_USER_HOME=" + directory,
                               "DUO_STATE_DIR=" + directory + "/State"]
            var argv = arguments.map { strdup($0) } + [nil]
            var envp = environment.map { strdup($0) } + [nil]
            defer { (argv + envp).forEach { free($0) } }
            guard !argv.dropLast().contains(nil), !envp.dropLast().contains(nil) else {
                throw CountFailure("Could not prepare language probe")
            }
            var pid: pid_t = 0
            guard posix_spawn(&pid, executable, nil, nil, &argv, &envp) == 0 else {
                throw CountFailure("Could not launch language probe")
            }
            var status: Int32 = 0
            while waitpid(pid, &status, 0) == -1 {
                if errno != EINTR { throw CountFailure("Could not wait for language probe") }
            }
            return status == 0
        }
        try files.removeItem(atPath: directory)
        guard !files.fileExists(atPath: directory) else { throw CountFailure("Fixture cleanup failed") }
        return try result.get()
    }

    static func run(_ language: String) throws {
        guard Bundle.main.bundleIdentifier == "local.duoupdater.acceptance.remote-counts",
              ["en", "zh-Hans"].contains(language),
              ProcessInfo.processInfo.environment["HOME"] == home(language),
              ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"] == home(language),
              DuoStateDirectory.base.path == home(language) + "/State",
              Bundle.main.preferredLocalizations.first == language,
              UserDefaults.standard.object(forKey: "remoteLinuxDevices") == nil else {
            throw CountFailure("Expected an isolated \(language) process with no configured hosts")
        }
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.finishLaunching()
        let model = RemoteLinuxWorkbenchModel()
        let device = RemoteLinuxWorkbenchModel.Device(
            host: "example.invalid", identityPath: nil, backgroundEnabled: false)
        let root = VStack(alignment: .leading, spacing: 12) {
            RemoteGroupSummary(model: model, group: "APT")
            RemoteGroupWarnings(model: model, group: "APT")
            RemoteHostConnection(model: model, device: device)
        }.padding()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 660, height: 510),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.title = "Remote package counts"
        window.contentView = NSHostingView(rootView: root)
        window.center()
        window.makeKeyAndOrderFront(nil)
        defer { window.close() }

        let english = language == "en"
        let prefix = english ? "english" : "chinese"
        var failures = [String]()
        var round = 0
        let noUpdates = english ? "No updates found" : "未发现更新"
        let indexes = english ? "All expected package indexes are available" : "所需的软件包索引均可用"
        var unresolvedLabels = Set<String>()
        @discardableResult
        func check(_ name: String, installed: Int, candidates: Int, unresolved: Int = 0) throws -> [String] {
            round += 1
            let list = Date(timeIntervalSince1970: 1_700_000_000 + Double(round * 86400))
            let update = list.addingTimeInterval(5400)
            try model.loadSample(device, round: round, installed: installed, candidates: candidates,
                                 unresolved: unresolved, listDate: list, checkDate: update)
            let known = english ? "\(candidates) known update candidate" + (candidates == 1 ? "" : "s")
                                : "\(candidates) 个已知候选更新"
            let count = english ? "\(installed) installed package" + (installed == 1 ? "" : "s")
                                : "\(installed) 个已安装软件包"
            let latest = (english ? "Last update result " : "上次更新检查结果 ") + update.formatted()
            let status = [known, count + " · " + list.formatted(), latest]
            var expected = status
            if candidates > 0 {
                expected.append(english ? "\(candidates) update candidate" + (candidates == 1 ? "" : "s")
                                        : "\(candidates) 个候选更新")
            } else if unresolved == 0 {
                expected.append(noUpdates)
            }
            if round > 1 { expected.append(indexes) }
            let labels = try visibleText(in: window, containing: latest)
            let previousFailures = failures.count
            for value in expected where !labels.contains(value) {
                failures.append("\(prefix)-\(name) missing: \(value)")
            }
            if (candidates > 0 || unresolved > 0) && labels.contains(noUpdates) {
                failures.append("\(prefix)-\(name) incorrectly reported no updates")
            }
            if unresolved > 0 {
                let reason = english ? "\(unresolved) unresolved package" + (unresolved == 1 ? "" : "s")
                                     : "\(unresolved) 个无法解析的软件包"
                unresolvedLabels.insert(reason)
                let warning = RemoteGroupWarnings(model: model, group: "APT")
                guard let source = model.results[device.id]?.sources["apt"],
                      let message = warning.countWarning(source) else {
                    throw CountFailure("Missing incomplete-check warning")
                }
                if !message.components(separatedBy: "\n").contains(reason) {
                    failures.append("\(prefix) warning missing: \(reason)")
                }
                if !labels.contains(reason) { failures.append("\(prefix) indexes missing: \(reason)") }
            } else if !labels.isDisjoint(with: unresolvedLabels) {
                failures.append("\(prefix)-\(name) retained an unresolved package count")
            }
            if failures.count != previousFailures {
                failures.append("Observed: \(labels.sorted())")
            }
            return status
        }

        let previous = try check("empty", installed: 0, candidates: 0)
        model.beginRefresh(device)
        let checking = english ? "Checking for updates…" : "正在检查更新…"
        func checkPending(containing marker: String) throws {
            let labels = try visibleText(in: window, containing: marker)
            guard labels.isSuperset(of: previous + [checking]), !labels.contains(noUpdates) else {
                throw CountFailure("Incorrect query status during refresh: \(labels.sorted())")
            }
        }
        try checkPending(containing: checking)
        try expandIndexes(in: window)
        try checkPending(containing: indexes)
        if failures.isEmpty { print("CASE \(prefix)-empty") }
        let before = failures.count
        for number in [1, 2] {
            try check("incomplete", installed: number, candidates: 0, unresolved: number)
        }
        if before == failures.count { print("CASE \(prefix)-incomplete") }
        for (name, number) in [("singular", 1), ("plural", 2)] {
            let before = failures.count
            try check(name, installed: number, candidates: number)
            if number == 1 { try check(name, installed: 2, candidates: 1) }
            if before == failures.count { print("CASE \(prefix)-\(name)") }
        }
        if !failures.isEmpty { throw CountFailure(failures.joined(separator: "\n")) }
    }

    // Only ask our own process for the mounted SwiftUI accessibility tree.
    // This works without a system-wide accessibility grant or global input.
    private static func attribute(_ item: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(item, name as CFString, &value) == .success else { return nil }
        return value
    }

    private static func elements(in window: NSWindow) -> [AXUIElement] {
        func visit(_ item: AXUIElement) -> [AXUIElement] {
            let children = attribute(item, kAXChildrenAttribute) as? [AXUIElement] ?? []
            return [item] + children.flatMap(visit)
        }
        var bounds = window.frame
        bounds.origin.y = (NSScreen.screens.first?.frame.maxY ?? 0) - bounds.maxY
        return visit(AXUIElementCreateApplication(getpid())).filter { item in
            guard let point = attribute(item, kAXPositionAttribute), CFGetTypeID(point) == AXValueGetTypeID(),
                  let size = attribute(item, kAXSizeAttribute), CFGetTypeID(size) == AXValueGetTypeID() else { return false }
            var frame = CGRect.zero
            return AXValueGetValue(point as! AXValue, .cgPoint, &frame.origin)
                && AXValueGetValue(size as! AXValue, .cgSize, &frame.size)
                && frame.intersects(bounds)
        }
    }

    private static func expandIndexes(in window: NSWindow) throws {
        guard let triangle = elements(in: window).first(where: {
            attribute($0, kAXRoleAttribute) as? String == kAXDisclosureTriangleRole
        }), AXUIElementPerformAction(triangle, kAXPressAction as CFString) == .success else {
            throw CountFailure("Could not expand APT Indexes")
        }
    }

    private static func visibleText(in window: NSWindow, containing marker: String) throws -> Set<String> {
        let deadline = Date().addingTimeInterval(4)
        var previous = Set<String>()
        var values = Set<String>()
        repeat {
            RunLoop.main.run(until: Date().addingTimeInterval(0.04))
            window.displayIfNeeded()
            values = Set(elements(in: window).compactMap {
                guard attribute($0, kAXRoleAttribute) as? String == kAXStaticTextRole else { return nil }
                return attribute($0, kAXValueAttribute) as? String
            })
            if values.contains(marker), values == previous { return values }
            previous = values
        } while Date() < deadline
        throw CountFailure("Missing refreshed label '\(marker)'. Found \(values.sorted())")
    }
}
