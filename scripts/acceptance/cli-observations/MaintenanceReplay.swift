import Foundation
import os

/// Replay the administrator receipts recorded over SSH in the isolated
/// build. Adapt only the fresh UUID of this preview. Never contact a host.
public actor MaintenanceReplay {
    // AX presses start a fresh SwiftUI task outside the driver's task-local scope.
    private static let connection = OSAllocatedUnfairLock<MaintenanceReplay?>(initialState: nil)
    static var current: MaintenanceReplay? { connection.withLock { $0 } }
    private let build: LinuxCLIManifest.Build
    private let source: String
    private let traces: [String: LinuxMaintenanceResponse]
    private var active: LinuxMaintenancePlan?
    private var completed = Set<String>()
    private var activeTrace: LinuxMaintenanceRecord?
    public private(set) var actions: [String] = []
    public private(set) var reads: [String] = []
    public private(set) var cachedReads: [Bool] = []
    private var holdPreview = false
    private var previewGate: CheckedContinuation<Void, Never>?
    private var heldOnly = false
    public var previewPaused: Bool { previewGate != nil }
    public func holdNextPreview() { holdPreview = true }
    public func resumePreview() {
        holdPreview = false
        previewGate?.resume()
        previewGate = nil
    }

    public func withHeldPackages() { heldOnly = true }
    public private(set) var otherConnections = 0
    private var disconnected = false
    private var lostResponse = false
    private var waitingForReceipt = false
    public enum Session: Sendable { case verified, rekeyed, anotherAccount, legacy, offline }
    private var session = Session.verified
    private var failedCheck = false

    public init(_ manifest: LinuxCLIManifest, source: String) throws {
        self.source = source
        let abi = source == "apt" ? "x86_64" : "aarch64"
        guard let build = manifest.builds.first(where: { $0.abi == abi }) else { throw RemoteLinuxError.invalidManifest }
        self.build = build
        let data = try Data(contentsOf: manifest.directory.appending(path: "maintenance-\(source).json"))
        let traces = try JSONDecoder().decode([String: LinuxMaintenanceResponse].self, from: data)
        let invalid = RemoteLinuxError.invalidResponse
        for name in ["refresh", "single", "batch", "partial"] {
            guard let record = traces[name]?.records?.first, record.plan.source == source,
                  record.result == (name == "partial" ? .partial : .success),
                  record.plan.account == "observer" else { throw invalid }
        }
        guard let single = traces["single"]?.records?.first?.plan, single.targets.count == 1,
              single.changes.contains(where: { $0.name == "duo-obsolete" && $0.target.isEmpty }),
              let batch = traces["batch"]?.records?.first?.plan, batch.targets.count == 2,
              batch.changes.filter({ $0.name == "duo-shared" && $0.current.isEmpty }).count == 1
        else { throw invalid }
        self.traces = traces
    }

    public func disconnect() { disconnected = true }
    public func loseResponse() { lostResponse = true }
    public func simulate(_ value: Session) { session = value }
    public func failCheck(_ value: Bool) { failedCheck = value }

    @MainActor public static func withHost(_ replay: MaintenanceReplay, body: @MainActor () async throws -> Void) async throws {
        connection.withLock { $0 = replay }
        defer { connection.withLock { $0 = nil } }
        try await body()
    }

    func run(_ args: [String], input: FileHandle?, output: (@Sendable (Data) -> Void)?) async throws -> ChildProcess.Outcome {
        let invalid = RemoteLinuxError.invalidResponse
        guard let command = args.last else { throw invalid }
        var data = Data()
        if args.contains("-vvvG") || args.contains("-G") || args.contains("-O") {
        } else if let index = args.firstIndex(of: "-E") {
            if session == .offline { throw RemoteLinuxError.timedOut(stage: "preflight") }
            let other = args.contains("other.maintenance.invalid")
            guard other || args.contains("maintenance.invalid"), command.contains(build.sha256) else { throw invalid }
            if other { otherConnections += 1 }
            let log = URL(fileURLWithPath: args[index + 1])
            let key = session == .rekeyed ? "replaced" : "maintenance"
            let login = session == .anotherAccount ? "another" : "observer"
            let info = "debug1: Server host key: fixture SHA256:\(key)\ndebug1: Authenticating to fixture as '\(login)'\n"
            try Data(info.utf8).write(to: log, options: .withoutOverwriting)
            let platform = build.abi == "x86_64" ? "Linux x86_64 64 2-62" : "Linux aarch64 64 2-183"
            data = Data("Linux \(build.abi)\0\(platform)\0Test\0\(build.sha256)  -\n\0\0".utf8)
        } else if command.contains("capabilities --json"), session == .legacy {
            data = Data("""
            {"platform":"linux","handshakeVersion":1,"backend":"apt","version":"\(build.version)",
            "build":"\(build.build)","channel":"\(build.channel)","operations":{"list":[1],"check":[1]},"manualOnly":true}
            """.utf8)
        } else if command.contains("capabilities --json") {
            let group = source == "apt" ? "APT" : "DNF"
            data = Data("""
            {"platform":"linux","handshakeVersion":1,"backend":"\(source)","version":"\(build.version)",
            "build":"\(build.build)","channel":"\(build.channel)","operations":{},"manualOnly":true,
            "queryCache":\(source == "apt"),"directory":{"version":1,"sources":[{"id":"\(source)","group":"\(group)","operations":{"list":[2],"check":[2]}}]}}
            """.utf8)
        } else if command.contains("sudo") {
            guard let raw = try input?.readToEnd(),
                  let request = try JSONSerialization.jsonObject(with: raw) as? [String: Any],
                  request["schema"] as? Int == 1, let action = request["action"] as? String,
                  let id = request["id"] as? String,
                  let scope = LinuxMaintenanceScope.allCases.first(where: {
                      command == "/bin/sh -c 'exec /usr/bin/sudo -n -k -- /usr/local/libexec/duo-packages/operate \(source) \($0.rawValue)'"
                  }) else { throw invalid }
            actions.append(action)
            let targets = try JSONDecoder().decode([LinuxPackageChange].self,
                from: JSONSerialization.data(withJSONObject: request["targets"] as Any))
            if action == "preview" {
                if holdPreview { await withCheckedContinuation { previewGate = $0 } }
                guard let recorded = traces.values.compactMap({ $0.records?.first }).first(where: {
                    $0.plan.scope == scope && $0.plan.targets == targets
                }) else { throw invalid }
                activeTrace = recorded
                let template = recorded.plan
                active = .init(id: id, source: source, account: template.account, digest: template.digest, scope: scope,
                               targets: targets, changes: template.changes, repositories: template.repositories, issued: template.issued)
                data = try JSONEncoder().encode(Reply(plan: active))
            } else {
                guard let plan = active, let recorded = activeTrace, scope == plan.scope,
                      action == "history" || plan.id == id else { throw invalid }
                if action == "execute" {
                    guard targets == plan.targets, request["digest"] as? String == plan.digest,
                          request["issued"] as? Int == plan.issued else { throw invalid }
                    if lostResponse {
                        lostResponse = false
                        return .init(terminationStatus: 1, uncaughtSignal: false, timedOut: false,
                                     standardOutput: Data(), standardError: Data())
                    }
                    if disconnected {
                        disconnected = false
                        waitingForReceipt = true
                        throw RemoteLinuxError.timedOut(stage: "fixture")
                    }
                }
                let pending = waitingForReceipt
                if pending {
                    guard action == "status" else { throw invalid }
                    waitingForReceipt = false
                } else {
                    completed.formUnion(plan.targets.map(\.name))
                }
                let record = LinuxMaintenanceRecord(plan: plan, started: recorded.started,
                                                    finished: pending ? nil : recorded.finished,
                                                    result: pending ? .pending : recorded.result, sequence: 1)
                data = try JSONEncoder().encode(Reply(records: [record]))
            }
        } else {
            guard let output, command.contains(build.sha256), command.contains("--manual-only"),
                  command.contains(source), input == nil else { throw invalid }
            let check = command.contains(" check --source")
            guard check || command.contains(" list --source") else { throw invalid }
            let op = check ? "check" : "list"
            reads.append(op)
            cachedReads.append(command.contains("--cache"))
            if failedCheck && check { throw invalid }
            var lines = [String]()
            for name in ["batch", "single", "partial"] {
                guard let targets = traces[name]?.records?.first?.plan.targets else { throw invalid }
                for item in targets where heldOnly || !completed.contains(item.name) {
                    var row = ["name": item.name, "architecture": item.arch, "installedVersion": item.current]
                    if source == "dnf5" { row["entryID"] = "\(item.name)|\(item.arch)|\(item.current)" }
                    var fields: [String: Any] = row
                    if source == "apt" { fields["held"] = heldOnly }
                    if check {
                        fields["candidateVersion"] = item.target
                        if source == "apt" { fields["candidateSources"] = ["fixture"] }
                    }
                    lines.append(String(decoding: try JSONSerialization.data(withJSONObject: fields), as: UTF8.self))
                }
            }
            lines.insert(#"{"command":"\#(op)","platform":"linux","rowCount":\#(lines.count),"schemaVersion":2,"source":"\#(source)"}"#, at: 0)
            if check {
                let extra: String
                if source != "apt" {
                    extra = ""
                } else if heldOnly {
                    extra = #","indexCoverage":"complete","unresolvedPackages":[],"repositories":[{"source":"fixture","expired":false,"indexes":[{"description":"Packages","file":"Packages"}]}]"#
                } else {
                    extra = #","indexCoverage":"none","unresolvedPackages":[],"repositories":[]"#
                }
                lines.append(#"{"checkedAt":"2026-12-13T11:52:26Z","complete":\#(source != "apt" || heldOnly),"type":"summary"\#(extra)}"#)
            }
            data = Data((lines.joined(separator: "\n") + "\n").utf8)
            output(data)
        }
        return .init(terminationStatus: 0, uncaughtSignal: false, timedOut: false, standardOutput: data, standardError: Data())
    }

    private struct Reply: Encodable {
        let schema = 1
        var plan: LinuxMaintenancePlan?
        var records: [LinuxMaintenanceRecord]?
    }
}
