import Foundation

/// A separate administrator grant is required for each pair of source and scope.
/// An empty selection is valid only for metadata refresh.
public enum LinuxMaintenanceScope: String, Codable, CaseIterable, Sendable {
    case refresh, upgrade
}

public struct LinuxPackageChange: Codable, Hashable, Sendable {
    public let name, arch, current, target: String

    public init?(_ row: LinuxPackageRow) {
        guard !row.held, row.fingerprint == nil, let candidate = row.candidateVersion,
              !candidate.isEmpty, !row.installedVersion.isEmpty, candidate != row.installedVersion else { return nil }
        name = row.name
        arch = row.architecture
        current = row.installedVersion
        target = candidate
    }

    var valid: Bool {
        name.wholeMatch(of: /[a-zA-Z0-9][a-zA-Z0-9+_.\-]{0,199}/) != nil &&
        arch.wholeMatch(of: /[a-zA-Z0-9][a-zA-Z0-9_\-]{0,31}/) != nil &&
        [current, target].allSatisfy { $0.wholeMatch(of: /[a-zA-Z0-9.:_+~^%\-]{0,256}/) != nil }
        && current != target
    }
}

public struct LinuxMaintenancePlan: Codable, Equatable, Identifiable, Sendable {
    public let id, source, account, digest: String
    public let scope: LinuxMaintenanceScope
    public let targets, changes: [LinuxPackageChange]
    public let repositories: [String]
    public let issued: Int
}

public struct LinuxMaintenanceRecord: Codable, Identifiable, Sendable {
    public enum Result: String, Codable, Sendable { case pending, success, partial }
    public let plan: LinuxMaintenancePlan
    public let started: Int
    public let finished: Int?
    public let result: Result
    public let sequence: Int?
    public var id: String { plan.id }
}

public enum LinuxMaintenanceError: String, Error, Decodable, Sendable {
    case busy, unavailable, conflict, changed, partial, failed, unsupported, denied
}

public struct LinuxMaintenanceRequest: Encodable, Sendable {
    enum Action: String, Encodable { case preview, execute, history, status }
    let schema = 1
    let action: Action
    public let source: String
    public let scope: LinuxMaintenanceScope
    let targets: [LinuxPackageChange]
    let id: String
    let issued: Int
    let digest: String?
    let before: Int?
    private var confirmed: LinuxMaintenancePlan?
    private enum CodingKeys: String, CodingKey { case schema, action, targets, id, issued, digest, before }

    public static func preview(_ source: String, scope: LinuxMaintenanceScope,
                               targets: [LinuxPackageChange]) -> Self {
        .init(action: .preview, source: source, scope: scope, targets: targets,
              id: UUID().uuidString.lowercased(), issued: 0, digest: nil, before: nil)
    }

    public static func execute(_ plan: LinuxMaintenancePlan) -> Self {
        .init(action: .execute, source: plan.source, scope: plan.scope, targets: plan.targets,
              id: plan.id, issued: plan.issued, digest: plan.digest, before: nil, confirmed: plan)
    }

    public static func history(_ source: String, scope: LinuxMaintenanceScope, before: Int? = nil) -> Self {
        .init(action: .history, source: source, scope: scope, targets: [], id: "", issued: 0,
              digest: nil, before: before)
    }

    public static func status(_ source: String, scope: LinuxMaintenanceScope, id: String) -> Self {
        .init(action: .status, source: source, scope: scope, targets: [], id: id, issued: 0,
              digest: nil, before: nil)
    }

    var command: String {
        get throws {
            guard ["apt", "dnf5"].contains(source) else { throw LinuxMaintenanceError.unsupported }
            if action == .preview || action == .execute {
                guard targets.isEmpty == (scope == .refresh), targets.count <= 128,
                      targets.allSatisfy({ $0.valid && !$0.current.isEmpty && !$0.target.isEmpty }),
                      Set(targets.map { $0.name + ":" + $0.arch }).count == targets.count
                else { throw LinuxMaintenanceError.conflict }
            }
            return "exec /usr/bin/sudo -n -k -- /usr/local/libexec/duo-packages/operate \(source) \(scope.rawValue)"
        }
    }

    func decode(_ bytes: Data, account: String) throws -> LinuxMaintenanceResponse {
        let invalid = RemoteLinuxError.invalidResponse
        guard LinuxWireJSON.isUTF8WithoutTrailingCommas(bytes),
              let response = try? JSONDecoder().decode(LinuxMaintenanceResponse.self, from: bytes),
              response.schema == 1 else { throw invalid }
        if let error = response.error {
            guard response.plan == nil, response.records == nil else { throw invalid }
            throw error
        }
        func validate(_ plan: LinuxMaintenancePlan) throws {
            guard plan.source == source, plan.scope == scope, plan.account == account,
                  UUID(uuidString: plan.id)?.uuidString.lowercased() == plan.id,
                  LinuxCLIManifest.isSHA256(plan.digest), plan.issued > 0,
                  (1...512).contains(plan.repositories.count),
                  plan.repositories.allSatisfy({ !$0.isEmpty && $0.utf8.count <= 1024 &&
                      $0.unicodeScalars.allSatisfy { !CharacterSet.controlCharacters.contains($0) && !$0.properties.isBidiControl } }),
                  plan.changes.isEmpty == (scope == .refresh), plan.targets.isEmpty == (scope == .refresh),
                  plan.changes.count <= 512, plan.changes.allSatisfy(\.valid),
                  Set(plan.changes.map { $0.name + ":" + $0.arch }).count == plan.changes.count,
                  plan.targets.count <= 128, Set(plan.targets).count == plan.targets.count,
                  plan.targets.allSatisfy({ !$0.current.isEmpty && !$0.target.isEmpty }),
                  Set(plan.targets).isSubset(of: Set(plan.changes))
            else { throw invalid }
            if action != .history, plan.id != id { throw invalid }
            if action == .preview || action == .execute, plan.targets != targets { throw invalid }
            if action == .execute, plan != confirmed { throw invalid }
        }
        if action == .preview {
            guard let plan = response.plan, response.records == nil else { throw invalid }
            try validate(plan)
        } else {
            guard response.plan == nil, let records = response.records,
                  records.count <= (action == .history ? 10 : 1),
                  action != .execute || records.count == 1,
                  Set(records.map(\.id)).count == records.count else { throw invalid }
            var cursor = before
            for record in records {
                try validate(record.plan)
                guard record.started >= record.plan.issued, (record.finished ?? 1) > 0,
                      (record.finished == nil) == (record.result == .pending) else { throw invalid }
                if action == .history {
                    guard let sequence = record.sequence, sequence > 0,
                          cursor.map({ sequence < $0 }) ?? true else { throw invalid }
                    cursor = sequence
                }
            }
        }
        return response
    }
}

public struct LinuxMaintenanceResponse: Decodable, Sendable {
    let schema: Int
    let error: LinuxMaintenanceError?
    public let plan: LinuxMaintenancePlan?
    public let records: [LinuxMaintenanceRecord]?
}
