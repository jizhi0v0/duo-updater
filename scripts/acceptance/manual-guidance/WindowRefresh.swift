import DuoUpdaterCore
import Foundation
import Synchronization

/// Only the provider's inputs are scripted. Hold the first disk snapshot so
/// opens and key-window notifications can queue in a deterministic order.
@MainActor
private final class WindowTool: CLIToolProvider {
    nonisolated let kind = CLIToolKind.fx
    nonisolated let readsGitHubAPI = false
    let path = DuoStateDirectory.base.appendingPathComponent("fx").path
    var version = "1"
    var scans = 0
    var checks = 0
    var pending: CheckedContinuation<Void, Never>?

    func scan() async -> [CLIToolSighting] {
        let snapshot = CLIToolSighting(kind: kind, path: path, version: version)
        scans += 1
        if scans == 1 {
            await withCheckedContinuation { pending = $0 }
        }
        return [snapshot]
    }

    func resume() {
        pending?.resume()
        pending = nil
    }

    func check() async -> CLIToolReport {
        checks += 1
        let status = CLIToolStatus(kind: kind, path: path, installedVersion: version, latestVersion: version,
                                   channel: nil, state: .upToDate, oneClick: nil, withheld: nil, note: nil,
                                   detail: .fx(FxInstall(path: path, version: version)))
        return CLIToolReport(kind: kind, statuses: [status], context: .fx(FxSettings()))
    }

    func update(_ status: CLIToolStatus, progress: @escaping @Sendable (String) -> Void) async -> CLIToolUpdateOutcome {
        .notOffered
    }

    func releaseNotes(for status: CLIToolStatus, force: Bool) async throws -> Changelog {
        throw Failure("Unexpected notes request")
    }
}

@MainActor
func checkWindowRefresh(aged: Bool) async throws {
    let tool = WindowTool()
    let clock = Mutex(Date())
    let model = CLIToolsModel(providers: [tool], now: { clock.withLock { $0 } })
    let lanes = RefreshLanes()
    lanes.add(model.lane)
    await lanes.handle(.popoverOpen)
    try require(tool.checks == 1 && tool.scans == 0 && model.statuses.map(\.installedVersion) == ["1"],
                "First open did not publish the installed version")
    if aged { clock.withLock { $0.addTimeInterval(CLIToolsModel.recheckInterval) } }

    var events: [RefreshLaneEvent] = []
    model.lane.onEvent = { events.append($0) }
    let first: RefreshTrigger = aged ? .workbenchFocus : .popoverOpen
    let opening = Task { await lanes.handle(first) }
    defer { tool.resume() }
    try await waitFor("Initial scan never started") { tool.pending != nil }
    if !aged { tool.version = "2" }
    let queued: [RefreshTrigger] = aged
        ? [.workbenchFocus, .workbenchOpen, .afterAction("install"), .popoverOpen]
        : [.workbenchFocus, .popoverOpen, .workbenchFocus, .popoverOpen, .workbenchFocus, .popoverOpen, .workbenchFocus]
    var callers: [Task<Void, Never>] = []
    for (index, trigger) in queued.enumerated() {
        callers.append(Task { await lanes.handle(trigger) })
        try await waitFor("Window event did not join the in-flight scan") {
            events.count == index + 1 && events.last == .joined(trigger)
        }
    }
    opening.cancel()
    tool.resume()
    await opening.value
    for caller in callers { await caller.value }

    // Focus ignores age. A mutation reads for itself, then the next open
    // must look again even if an earlier open in this batch already scanned.
    let runs: [RefreshTrigger] = aged ? [.workbenchOpen, .popoverOpen] : queued
    let decisions: [RefreshLaneEvent] = [.decided(first, runs: false)] + queued.map { trigger in
        .decided(trigger, runs: runs.contains(trigger))
    }
    try require(Array(events.dropFirst(queued.count)) == decisions + [.passFinished(answering: runs)],
                "Scan sharing changed the refresh decisions")
    try require(tool.scans == (aged ? 4 : 2) && tool.checks == 2
                && model.statuses.map(\.installedVersion) == [tool.version],
                "Stale result, repeated scans or lost check")
    let previous = tool.scans
    await lanes.handle(.popoverOpen)
    try require(tool.scans == previous + 1 && tool.checks == 2, "A later open must rescan without a needless check")
    await lanes.handle(.backgroundTick(interval: nil))
    try require(tool.checks == 2, "Manual-only schedule was ignored")
    tool.version = "3"
    await lanes.handle(.manual)
    try require(tool.checks == 3 && model.statuses.map(\.installedVersion) == ["3"], "Manual check lost its result")
}

/// Exercise actual prefix and package discovery. Record the signature
/// boundary without executing node or trusting a test binary.
func checkNpmWindowScan() throws {
    let files = FileManager.default
    let root = DuoStateDirectory.base.appendingPathComponent("npm-\(UUID().uuidString)")
    let node = root.appendingPathComponent("bin/node")
    try files.createDirectory(at: root, withIntermediateDirectories: false)
    do {
        try files.createDirectory(at: node.deletingLastPathComponent(), withIntermediateDirectories: false)
        try Data().write(to: node)
        try files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: node.path)
        func write(_ name: String, command: Bool) throws {
            let directory = root.appendingPathComponent("lib/node_modules/\(name)")
            try files.createDirectory(at: directory, withIntermediateDirectories: true)
            var package = ["name": name, "version": "1.0.0"]
            if command { package["bin"] = "cli.js" }
            try JSONSerialization.data(withJSONObject: package).write(to: directory.appendingPathComponent("package.json"))
        }
        try write("npm", command: true)
        try write("corepack", command: true)
        try write("library", command: false)
        let signatures = Mutex<[URL]>([])
        let prefix = NodePrefix(path: root.path, source: .nvm, layoutNodeVersion: "24.0.0")
        let scanner = NpmScanner(home: root, prefixes: [prefix]) { url in
            signatures.withLock {
                $0.append(url)
                return $0.count == 1 ? .vendor : .invalid
            }
        }
        try require(scanner.scan().isEmpty && signatures.withLock { $0.isEmpty },
                    "A prefix with no CLI rows triggered verification")
        try write("first", command: true)
        try write("@example/second", command: true)
        let rows = scanner.scan()
        try require(rows.map(\.name) == ["@example/second", "first"]
                    && rows.map(\.runtime.nodeSignature) == [.vendor, .vendor]
                    && signatures.withLock { $0 } == [node.resolvingSymlinksInPath()],
                    "Commands from one prefix did not share the correct runtime")
        let next = scanner.scan()
        try require(next.map(\.name) == rows.map(\.name)
                    && next.map(\.runtime.nodeSignature) == [.invalid, .invalid]
                    && signatures.withLock { $0.count } == 2, "A new scan reused stale trust")
    } catch {
        try files.removeItem(at: root)
        throw error
    }
    try files.removeItem(at: root)
}
