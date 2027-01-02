
// Compiled at the end of RemoteLinuxWorkbench.swift in the acceptance app only.
import AppKit

@MainActor private var countDefaults: UserDefaults!
private let countDomain = "local.duoupdater.acceptance.remote-counts."

private actor CountTransport: RemotePackageQuerying {
    private var sessions: [[String]] = []
    private var failList = true
    private var holdList = false
    private var finish: CheckedContinuation<Void, Never>?
    private var started: CheckedContinuation<Void, Never>?
    func holdNextList() { holdList = true }
    func waitForList() async {
        if finish == nil { await withCheckedContinuation { started = $0 } }
    }
    func releaseList() {
        finish?.resume()
        finish = nil
    }
    func setFailure(_ value: Bool) { failList = value }
    func take() -> [[String]] {
        defer { sessions = [] }
        return sessions
    }

    func queryManaged(
        _ operations: [LinuxPackageOperation], manifest: LinuxCLIManifest, approval: LinuxCLISyncRequest?,
        manualOnly: Bool,
        verified: @escaping @Sendable (LinuxCLIManifest.Build, RemoteLinuxClient.Security, [LinuxPackageSource]) async -> Void,
        missingInventory: @escaping @Sendable () async -> Set<String>,
        receive: @escaping @Sendable (String, LinuxPackageOperation, Result<LinuxPackageSnapshot, any Error>) async -> Void
    ) async throws {
        guard let build = manifest.builds.first, manualOnly else { throw CountFailure("Missing managed query") }
        await verified(build, try LinuxPackageSnapshot.countSecurity(), [.legacy])
        let reads = try await RemoteLinuxClient.countQueries(operations: operations, failList: failList,
                                                             missing: missingInventory, receive: receive)
        sessions.append(reads)
        if holdList && operations == [.list] {
            holdList = false
            await withCheckedContinuation { continuation in
                finish = continuation
                started?.resume()
                started = nil
            }
        }
    }
}

@MainActor @Observable
private final class SidebarFixture {
    var frequency = Preferences.CheckFrequency.hourly
    var path = NetworkPathState.assumedUsable
    var visible = true
    var appeared = false
    var date = Date(timeIntervalSince1970: 1_700_000_000)
}

private struct CountSidebar: View {
    let fixture: SidebarFixture
    let model: RemoteLinuxWorkbenchModel
    @FocusState private var focus: WorkbenchWindowView.SidebarTab?

    var body: some View {
        if fixture.visible {
            RemoteLinuxSidebar(model: model, packages: model.visiblePackages, searchText: "",
                               collapsed: .constant([]), selection: .constant(nil), focus: $focus,
                               addingHost: .constant(false))
                .onAppear { fixture.appeared = true }
                .onDisappear { fixture.appeared = false }
        } else {
            Text(verbatim: "Other tab")
        }
    }
}

private extension RemoteLinuxWorkbenchModel {
    static func exerciseManagedSession() async throws {
        let device = Device(host: "session.invalid", identityPath: nil)
        let model = RemoteLinuxWorkbenchModel(defaults: countDefaults, frequency: { .hourly }, networkPath: { .assumedUsable })
        model.devices = [device]
        let session = try InventorySessionFixture(manifest: model.manifest.get())
        let cache = LinuxInventoryCache(deviceID: device.id)
        try cache.save([.seedInventory()], for: device.destination(), security: LinuxPackageSnapshot.countSecurity())
        try await session.withSession {
            model.backgroundCheck()
            await model.finishReads()
        }
        guard await session.verifiedSequence(),
              Set(model.visiblePackages.map(\.row.name)) == ["cached-apt", "fresh-tool"],
              model.results[device.id]?.sources["apt"]?.snapshots[.check] != nil,
              model.results[device.id]?.sources["extra"]?.errors[.list] != nil,
              model.defaults.bool(forKey: device.inventoryAttemptKey) else {
            throw CountFailure("Managed inventory lost session reuse, serial reads or partial results")
        }
        let sources = model.results[device.id]!.sources.values.map(\.source)
        let saved = cache.load(for: try device.destination(), security: try LinuxPackageSnapshot.countSecurity(),
                               sources: sources)
        guard Set(saved.flatMap(\.packages).map(\.name)) == ["cached-apt", "fresh-tool"] else {
            throw CountFailure("Successful inventory did not survive partial failure on disk")
        }
        model.remove(device)
    }

    static func exerciseSidebar() async throws {
        let fixture = SidebarFixture()
        let transport = CountTransport()
        await transport.setFailure(false)
        let model = RemoteLinuxWorkbenchModel(defaults: countDefaults, now: { fixture.date }, frequency: { fixture.frequency }, networkPath: { fixture.path }, makeClient: { _ in transport })
        let device = Device(host: "sidebar.invalid", identityPath: nil)
        model.devices = [device]
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 360, height: 420),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.identifier = .init(WorkbenchWindowView.windowID)
        window.contentView = NSHostingView(rootView: CountSidebar(fixture: fixture, model: model))
        window.orderFront(nil)
        defer { window.close() }
        func settle() async throws {
            let deadline = Date().addingTimeInterval(2)
            while fixture.appeared != fixture.visible && Date() < deadline {
                try await Task.sleep(for: .milliseconds(20))
            }
            guard fixture.appeared == fixture.visible else { throw CountFailure("Sidebar did not transition") }
            await model.finishReads()
        }
        func focus(_ window: NSWindow) {
            NotificationCenter.default.post(name: NSWindow.didBecomeKeyNotification, object: window)
        }
        try await settle()
        guard await transport.take() == [["list"]] else { throw CountFailure("Entering Remote missed inventory") }
        fixture.date.addTimeInterval(60)
        focus(NSWindow())
        guard model.queryRound == 1 else { throw CountFailure("Another window triggered SSH") }
        focus(window)
        focus(window)
        await model.finishReads()
        guard await transport.take() == [["list"]] else { throw CountFailure("Wrong workbench focus count") }
        fixture.visible = false
        try await settle()
        fixture.date.addTimeInterval(60)
        focus(window)
        guard model.queryRound == 2 else { throw CountFailure("Hidden Remote tab triggered SSH") }
        fixture.frequency = .manual
        fixture.visible = true
        try await settle()
        focus(window)
        guard model.queryRound == 2 else { throw CountFailure("Manual-only preference triggered SSH") }
        fixture.frequency = .hourly
        for path in [NetworkPathState(isSatisfied: false, isConstrained: false, isExpensive: false),
                     NetworkPathState(isSatisfied: true, isConstrained: true, isExpensive: false),
                     NetworkPathState(isSatisfied: true, isConstrained: false, isExpensive: true)] {
            fixture.path = path
            focus(window)
            guard model.queryRound == 2 else { throw CountFailure("Restricted network triggered SSH") }
        }
        fixture.path = .assumedUsable
        focus(window)
        await model.finishReads()
        guard await transport.take() == [["list"]] else { throw CountFailure("Reopened Remote missed focus") }
        model.remove(device)
    }


    func finishReads() async {
        for _ in 0..<2 {
            let reads = tasks.values.map(\.task)
            for task in reads { await task.value }
        }
    }

    static func exerciseSchedule() async throws {
        let transport = CountTransport()
        var date = Date(timeIntervalSince1970: 1_700_000_000)
        let device = Device(host: "fixture.invalid", identityPath: nil)
        let disabled = Device(host: "disabled.invalid", identityPath: nil, backgroundEnabled: false)
        func start() -> RemoteLinuxWorkbenchModel {
            let model = RemoteLinuxWorkbenchModel(defaults: countDefaults, now: { date }, frequency: { .hourly }, networkPath: { .assumedUsable }, makeClient: { _ in transport })
            model.devices = [device, disabled]
            return model
        }
        let first = start()
        var events = [RefreshLaneEvent]()
        first.lane.onEvent = { events.append($0) }
        for trigger in [RefreshTrigger.workbenchOpen, .workbenchFocus, .popoverOpen] {
            await first.lane.handle(trigger)
            guard events.contains(.decided(trigger, runs: false)), first.queryRound == 0 else {
                throw CountFailure("Global refresh scheduled a remote query")
            }
        }
        first.backgroundCheck()
        first.refreshVisibleInventory()
        await first.finishReads()
        guard await transport.take() == [["check", "list"]],
              first.results[device.id]?.sources["apt"]?.errors[.list] != nil else {
            throw CountFailure("Expected a single session and a failed list after check")
        }
        await transport.setFailure(false)
        date.addTimeInterval(120)
        let next = start()
        next.refreshVisibleInventory()
        next.backgroundCheck()
        await next.finishReads()
        guard await transport.take() == [["check"]], next.visiblePackages.isEmpty else {
            throw CountFailure("Restart retried a failed list")
        }
        next.refresh(device)
        await next.finishReads()
        let manual = await transport.take()
        guard manual.count == 1, manual.first?.sorted() == ["check-retryable", "list-retryable"],
              next.visiblePackages.count == 2 else { throw CountFailure("Manual recovery failed") }
        let restored = start()
        date.addTimeInterval(59)
        restored.refreshVisibleInventory()
        guard restored.tasks.isEmpty else { throw CountFailure("Throttling did not survive restart") }
        date.addTimeInterval(1)
        restored.backgroundCheck()
        await restored.finishReads()
        guard await transport.take() == [["check"]], restored.visiblePackages.count == 2 else {
            throw CountFailure("Cached list triggered a query")
        }
        let concurrent = start()
        let reverse = Device(host: "concurrent.invalid", identityPath: nil)
        concurrent.devices = [reverse]
        concurrent.refreshVisibleInventory()
        concurrent.backgroundCheck()
        concurrent.backgroundCheck()
        await concurrent.finishReads()
        guard await transport.take() == [["list"], ["check"]], concurrent.tasks.isEmpty,
              concurrent.results[reverse.id]?.sources["apt"]?.snapshots[.check] != nil else {
            throw CountFailure("Foreground inventory displaced or duplicated the due check")
        }
        concurrent.remove(reverse)
        // Keep the old session open across disable and re-enable. A tick
        // queued before cancellation expires. A fresh one must survive.
        for newTick in [false, true] {
            let overlap = start()
            let host = Device(host: "overlap.invalid", identityPath: nil)
            overlap.devices = [host]
            await transport.holdNextList()
            overlap.refreshVisibleInventory()
            await transport.waitForList()
            overlap.backgroundCheck()
            var off = host
            off.backgroundEnabled = false
            try overlap.store(off)
            guard overlap.tasks[host.id]?.task.isCancelled == true else {
                throw CountFailure("Disabling the host did not cancel the list")
            }
            try overlap.store(host)
            if newTick {
                overlap.backgroundCheck()
                overlap.backgroundCheck()
            }
            await transport.releaseList()
            await overlap.finishReads()
            let reads = await transport.take()
            guard reads == (newTick ? [["list"], ["check"]] : [["list"]]), overlap.tasks.isEmpty,
                  (overlap.results[host.id]?.sources["apt"]?.snapshots[.check] != nil) == newTick else {
                throw CountFailure("Cancellation dropped a new check or revived a cancelled tick")
            }
            overlap.remove(host)
        }
        let second = Device(host: "second.invalid", identityPath: nil)
        restored.devices.append(second)
        restored.hostFilter = device.id
        guard restored.beginInspection(device) else { throw CountFailure("Cannot begin inspection") }
        restored.refreshVisibleInventory()
        guard restored.tasks.isEmpty else { throw CountFailure("Ignored scope or inspection") }
        restored.endInspection(device)
        restored.refreshVisibleInventory()
        restored.refreshVisibleInventory()
        guard Set(restored.tasks.keys) == [device.id] else { throw CountFailure("Wrong foreground host") }
        await restored.finishReads()
        guard await transport.take() == [["list"]], restored.results[device.id]?.sources["apt"]?.snapshots[.check] != nil
        else { throw CountFailure("Expected list only at 60 seconds, retaining the last check") }
        restored.hostFilter = nil
        restored.refreshVisibleInventory()
        guard Set(restored.tasks.keys) == [second.id] else { throw CountFailure("Expected independent throttling") }
        await restored.finishReads()
        guard await transport.take() == [["list"]] else { throw CountFailure("Unexpected foreground reads") }
        date.addTimeInterval(60)
        restored.hostFilter = device.id
        await transport.setFailure(true)
        restored.refreshVisibleInventory()
        await restored.finishReads()
        guard await transport.take() == [["list"]], restored.visiblePackages.count == 2,
              restored.results[device.id]?.sources["apt"]?.errors[.list] != nil,
              restored.results[device.id]?.sources["apt"]?.snapshots[.check] != nil else {
            throw CountFailure("Failed foreground list lost the previous result")
        }
        date.addTimeInterval(60)
        restored.refreshVisibleInventory()
        guard restored.tasks.isEmpty else { throw CountFailure("Foreground failure retried") }
        await transport.setFailure(false)
        let third = Device(host: "third.invalid", identityPath: nil)
        let fill = start()
        fill.devices = [third]
        fill.backgroundCheck()
        await fill.finishReads()
        guard await transport.take() == [["check", "list"]], fill.visiblePackages.count == 2 else {
            throw CountFailure("Missing background inventory")
        }
        fill.refreshVisibleInventory()
        guard fill.tasks.isEmpty else { throw CountFailure("Background fill did not throttle foreground") }
        let restart = start()
        restart.devices = [third]
        date.addTimeInterval(60)
        restart.backgroundCheck()
        await restart.finishReads()
        guard await transport.take() == [["check"]], restart.visiblePackages.count == 2 else {
            throw CountFailure("Automatic inventory lost across restart")
        }
        restart.remove(third)
        restored.remove(second)
        restored.remove(device)
        restored.remove(disabled)
    }

    func restoreSample(_ device: Device, date: Date) throws {
        let writer = RemoteLinuxWorkbenchModel(defaults: countDefaults)
        try writer.loadSample(device, round: 1, installed: 3, candidates: 2, unresolved: 0,
                              listDate: date, checkDate: date)
        let security = try LinuxPackageSnapshot.countSecurity()
        writer.results[device.id]?.cli?.security = security
        writer.saveInventory(device, round: 1)
        guard let build = try manifest.get().builds.first else { throw CountFailure("No bundled CLI") }
        devices = [device]
        results = [:]
        rebuildPackages()
        guard visiblePackages.isEmpty else { throw CountFailure("Inventory visible before verification") }
        prepareVerified(device, build: build, security: security, sources: [.legacy], operations: [.check])
        guard results[device.id]?.sources["apt"]?.pending == [.check],
              results[device.id]?.sources["apt"]?.snapshots[.check] == nil else {
            throw CountFailure("Restored an update result or changed the background query")
        }
        let check = LinuxPackageSnapshot.countSample(operation: .check, count: 0, unresolved: 0, receivedAt: Date())
        results[device.id]?.sources["apt"]?.receive(.check, round: 1, outcome: .success(check))
        rebuildPackages()
        guard Set(visiblePackages.map(\.row.name)) == ["pkg-0", "pkg-1", "pkg-2"],
              visiblePackages.allSatisfy({ $0.row.candidateVersion == nil && $0.device.id == device.id }) else {
            throw CountFailure("Empty check lost inventory or retained stale candidates")
        }
    }

    func changePeer(_ device: Device) throws {
        guard let build = try manifest.get().builds.first else { throw CountFailure("No bundled CLI") }
        prepareVerified(device, build: build, security: try LinuxPackageSnapshot.countSecurity(key: "changed"),
                        sources: [.legacy], operations: [.check])
        guard visiblePackages.isEmpty else { throw CountFailure("Peer inherited previous inventory") }
    }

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
            let identifier = UUID().uuidString
            let suite = countDomain + identifier
            defer {
                UserDefaults.standard.removePersistentDomain(forName: suite)
                UserDefaults.standard.synchronize()
            }
            let environment = ["DUO_COUNT_ID=" + identifier, "HOME=" + directory, "CFFIXED_USER_HOME=" + directory,
                               "DUO_STATE_DIR=" + directory + "/State"]
            // Seed and recover share only the isolated on-disk state.
            for phase in ["seed", "recover", "normal"] {
                var argv = (arguments + [phase]).map { strdup($0) } + [nil]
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
                if status != 0 { return false }
            }
            return true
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
              Bundle.main.preferredLocalizations.first == language else {
            throw CountFailure("Expected isolated language probe")
        }
        guard let identifier = ProcessInfo.processInfo.environment["DUO_COUNT_ID"],
              UUID(uuidString: identifier) != nil,
              let isolated = UserDefaults(suiteName: countDomain + identifier) else {
            throw CountFailure("Missing isolated preferences")
        }
        countDefaults = isolated
        if try runRestartPhase() { return }
        guard CommandLine.arguments.last == "normal",
              countDefaults.object(forKey: "remoteLinuxDevices") == nil else {
            throw CountFailure("Expected an isolated \(language) process with no configured hosts")
        }
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.finishLaunching()
        let model = RemoteLinuxWorkbenchModel.inventoryFixture()
        let device = RemoteLinuxWorkbenchModel.Device(
            host: "example.invalid", identityPath: nil, backgroundEnabled: false)
        let root = VStack(alignment: .leading, spacing: 12) {
            RemoteGroupSummary(model: model, group: "APT")
                .accessibilityElement(children: .contain).accessibilityIdentifier(Region.summary.rawValue)
            RemoteGroupWarnings(model: model, group: "APT")
                .accessibilityElement(children: .contain).accessibilityIdentifier(Region.warnings.rawValue)
            RemoteHostConnection(model: model, device: device)
                .accessibilityElement(children: .contain).accessibilityIdentifier(Region.host.rawValue)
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
        func isUnresolvedCount(_ text: String) -> Bool {
            text.contains(english ? " unresolved package" : " 个无法解析的软件包")
        }
        var seenStatus = Set<String>()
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
            var expected = status.map { Label(.host, $0) }
            if candidates > 0 {
                let text = english ? "\(candidates) update candidate" + (candidates == 1 ? "" : "s")
                                   : "\(candidates) 个候选更新"
                expected.append(Label(.summary, text))
            } else if unresolved == 0 {
                expected.append(Label(.summary, noUpdates))
            }
            let currentStatus = Set(expected.map(\.text))
            let stale = seenStatus.subtracting(currentStatus)
            seenStatus.formUnion(currentStatus)
            if round > 1 { expected.append(Label(.host, indexes)) }
            let labels = try visibleText(in: window, containing: Label(.host, latest))
            let previousFailures = failures.count
            for value in expected where !labels.matches(value) {
                failures.append("\(prefix)-\(name) missing or misplaced: \(value)")
            }
            if !labels.text.isDisjoint(with: stale) {
                failures.append("\(prefix)-\(name) retained a previous result")
            }
            if unresolved > 0 {
                let reason = english ? "\(unresolved) unresolved package" + (unresolved == 1 ? "" : "s")
                                     : "\(unresolved) 个无法解析的软件包"
                func hasOnlyCurrentReason(_ snapshot: Snapshot) -> Bool {
                    snapshot.text.filter(isUnresolvedCount) == Set([reason]) && snapshot.matches(Label(.host, reason))
                }
                let warning = RemoteGroupWarnings(model: model, group: "APT")
                guard let source = model.results[device.id]?.sources["apt"],
                      let message = warning.countWarning(source) else {
                    throw CountFailure("Missing incomplete-check warning")
                }
                if message.components(separatedBy: "\n").filter(isUnresolvedCount) != [reason] {
                    failures.append("\(prefix) warning expected only: \(reason)")
                }
                if !hasOnlyCurrentReason(labels) { failures.append("\(prefix) indexes expected only: \(reason)") }

                try toggleIndexes(in: window)
                let folded = try visibleText(in: window, containing: Label(.host, latest), excluding: { $0 == indexes })
                if !status.allSatisfy({ folded.matches(Label(.host, $0)) })
                    || !folded.text.filter(isUnresolvedCount).isEmpty || !folded.text.isDisjoint(with: stale) {
                    failures.append("\(prefix) incorrect collapsed status: \(folded.values)")
                }
                try toggleIndexes(in: window)
                let reopened = try visibleText(in: window, containing: Label(.host, indexes))
                if !expected.allSatisfy({ reopened.matches($0) }) || !hasOnlyCurrentReason(reopened)
                    || !reopened.text.isDisjoint(with: stale) {
                    failures.append("\(prefix) incorrect reopened status: \(reopened.values)")
                }
            } else if !labels.text.filter(isUnresolvedCount).isEmpty {
                failures.append("\(prefix)-\(name) retained an unresolved package count")
            }
            if failures.count != previousFailures {
                failures.append("Observed: \(labels.values)")
            }
            return status
        }

        let previous = try check("empty", installed: 0, candidates: 0)
        model.beginRefresh(device)
        let checking = english ? "Checking for updates…" : "正在检查更新…"
        func checkPending(containing marker: Label) throws {
            let labels = try visibleText(in: window, containing: marker)
            guard previous.allSatisfy({ labels.matches(Label(.host, $0)) }),
                  labels.matches(Label(.summary, checking)), labels.matches(marker),
                  labels.text.filter(isUnresolvedCount).isEmpty, !labels.text.contains(noUpdates) else {
                throw CountFailure("Incorrect query status during refresh: \(labels.values)")
            }
        }
        try checkPending(containing: Label(.summary, checking))
        try toggleIndexes(in: window)
        try checkPending(containing: Label(.host, indexes))
        seenStatus.insert(checking)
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
        var schedule: Result<Void, any Error>?
        Task { @MainActor in
            do {
                try await RemoteLinuxWorkbenchModel.exerciseManagedSession()
                try await RemoteLinuxClient.exerciseRefusals()
                try await RemoteLinuxWorkbenchModel.exerciseSchedule()
                try await RemoteLinuxWorkbenchModel.exerciseSidebar()
                schedule = .success(())
            } catch { schedule = .failure(error) }
        }
        let deadline = Date().addingTimeInterval(20)
        while schedule == nil && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.04)) }
        guard let schedule else { throw CountFailure("Schedule did not finish") }
        try schedule.get()
        let saved = Date(timeIntervalSince1970: 1_700_000_000)
        try model.restoreSample(device, date: saved)
        let cachedPrefix = english ? "Cached inventory · " : "已缓存列表 · "
        let restored = try visibleText(in: window, containing: Label(.summary, cachedPrefix + saved.formatted()))
        guard restored.matches(Label(.summary, noUpdates)) else { throw CountFailure("Missing fresh check") }
        try model.exerciseInventory(device, saved: saved) { date in
            if let date {
                _ = try visibleText(in: window, containing: Label(.summary, cachedPrefix + date.formatted()))
            } else {
                let count = english ? "1 installed package · " : "1 个已安装软件包 · "
                let latest = count + saved.addingTimeInterval(86400).formatted()
                let live = try visibleText(in: window, containing: Label(.host, latest))
                guard live.matches(Label(.summary, noUpdates)),
                      !live.text.contains(where: { $0.hasPrefix(cachedPrefix) }) else { throw CountFailure("Stale cached label") }
            }
        }
        try model.changePeer(device)
        let prompt = english ? "Refresh to load installed packages" : "刷新以加载已安装的软件包"
        // The restore just before the peer change uses a newer timestamp.
        _ = try visibleText(in: window, containing: Label(.summary, prompt),
                            excluding: { $0.hasPrefix(cachedPrefix) })
        for locale in Bundle.main.localizations where locale != "en" && locale != "Base" {
            guard let path = Bundle.main.path(forResource: locale, ofType: "lproj"),
                  let bundle = Bundle(path: path) else { throw CountFailure("Missing \(locale) resources") }
            let format = bundle.localizedString(forKey: "Cached inventory · %@", value: "<missing>", table: "RemoteInventory")
            let refresh = bundle.localizedString(forKey: "Refresh to load installed packages",
                                                 value: "<missing>", table: "RemoteInventory")
            guard String(format: format, "sample-date").contains("sample-date"),
                  !refresh.isEmpty, refresh != "<missing>" else {
                throw CountFailure("Incomplete inventory translations for \(locale)")
            }
        }
        print("CASE \(prefix)-inventory")
        if !failures.isEmpty { throw CountFailure(failures.joined(separator: "\n")) }
    }

    // Only ask our own process for the mounted SwiftUI accessibility tree.
    // This works without a system-wide accessibility grant or global input.
    private static func attribute(_ item: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(item, name as CFString, &value) == .success else { return nil }
        return value
    }

    private enum Region: String {
        case summary = "counts-summary", warnings = "counts-warnings", host = "counts-host"
    }

    private struct Label: Hashable {
        let region: Region
        let text: String
        init(_ region: Region, _ text: String) { self.region = region; self.text = text }
    }

    private struct Snapshot: Equatable {
        var values = Set<Label>()
        var text: Set<String> { Set(values.map(\.text)) }

        func matches(_ label: Label) -> Bool {
            values.contains(label) && !values.contains { $0.text == label.text && $0.region != label.region }
        }
    }

    private static func elements(in window: NSWindow) -> [(Region, AXUIElement)] {
        func visit(_ item: AXUIElement, parent: Region?) -> [(Region, AXUIElement)] {
            let id = attribute(item, kAXIdentifierAttribute) as? String
            let region = id.flatMap(Region.init(rawValue:)) ?? parent
            let children = attribute(item, kAXChildrenAttribute) as? [AXUIElement] ?? []
            return (region.map { [($0, item)] } ?? []) + children.flatMap { visit($0, parent: region) }
        }
        var bounds = window.frame
        bounds.origin.y = (NSScreen.screens.first?.frame.maxY ?? 0) - bounds.maxY
        return visit(AXUIElementCreateApplication(getpid()), parent: nil).filter { _, item in
            guard let point = attribute(item, kAXPositionAttribute), CFGetTypeID(point) == AXValueGetTypeID(),
                  let size = attribute(item, kAXSizeAttribute), CFGetTypeID(size) == AXValueGetTypeID() else { return false }
            var frame = CGRect.zero
            return AXValueGetValue(point as! AXValue, .cgPoint, &frame.origin)
                && AXValueGetValue(size as! AXValue, .cgSize, &frame.size)
                && frame.intersects(bounds)
        }
    }

    private static func toggleIndexes(in window: NSWindow) throws {
        guard let (_, triangle) = elements(in: window).first(where: { region, item in
            region == .host && attribute(item, kAXRoleAttribute) as? String == kAXDisclosureTriangleRole
        }), AXUIElementPerformAction(triangle, kAXPressAction as CFString) == .success else {
            throw CountFailure("Could not toggle APT Indexes")
        }
    }

    private static func visibleText(in window: NSWindow, containing marker: Label,
                                    excluding hidden: (String) -> Bool = { _ in false }) throws -> Snapshot {
        let deadline = Date().addingTimeInterval(4)
        var previous = Snapshot()
        repeat {
            RunLoop.main.run(until: Date().addingTimeInterval(0.04))
            window.displayIfNeeded()
            var current = Snapshot()
            for (region, item) in elements(in: window) {
                guard attribute(item, kAXRoleAttribute) as? String == kAXStaticTextRole,
                      let text = attribute(item, kAXValueAttribute) as? String else { continue }
                current.values.insert(Label(region, text))
            }
            if current.matches(marker), current == previous, !current.text.contains(where: hidden) {
                return current
            }
            previous = current
        } while Date() < deadline
        throw CountFailure("Did not reach stable visibility for '\(marker)'. Found \(previous.values)")
    }
}
