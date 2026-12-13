import Foundation

public enum LinuxPackageOperation: String, Codable, CaseIterable, Sendable {
    case list, check

    static let schema = 1
}

public struct LinuxPackageID: Codable, Hashable, Sendable {
    public let name: String
    public let architecture: String
}

public struct LinuxPackageRow: Codable, Identifiable, Sendable {
    public let name: String
    public let architecture: String
    public let installedVersion: String
    public let held: Bool
    public let candidateVersion: String?
    public let candidateSources: [String]?

    public var id: LinuxPackageID { LinuxPackageID(name: name, architecture: architecture) }
}

public struct LinuxCheckSummary: Codable, Sendable {
    public enum Coverage: String, Codable, Sendable {
        case none, partial, complete
    }

    public struct Repository: Codable, Sendable {
        public struct Index: Codable, Sendable {
            public let description: String
            public let architecture: String?
            public let file: String?
        }

        public let source: String
        public let releaseFile: String?
        public let date: String?
        public let validUntil: String?
        public let expired: Bool
        public let indexes: [Index]
    }

    public let type: String
    public let checkedAt: String
    public let indexCoverage: Coverage
    public let complete: Bool
    public let unresolvedPackages: [LinuxPackageID]
    public let repositories: [Repository]
}

public struct LinuxCLIIdentity: Codable, Sendable {
    public let version: String
    public let build: String?
    public let channel: String?
}

public struct LinuxSSHIdentity: Equatable, Sendable {
    let hostKey: String
    let account: String
}

/// Optional display metadata from the same SSH account as the inventory.
/// Parse apt-config's quoted values as data, never as shell input.
public struct LinuxAPTPaths: Sendable {
    public let binary: String
    public let status: String
    public let lists: String

    init?(_ output: Data) {
        guard let text = String(data: output, encoding: .utf8) else { return nil }
        let lines = text.components(separatedBy: "\n")
        guard lines.count == 4, lines[3].isEmpty else { return nil }
        func valid(_ path: String) -> Bool {
            path.hasPrefix("/") && path.unicodeScalars.allSatisfy {
                !CharacterSet.controlCharacters.contains($0) && !$0.properties.isBidiControl
            }
        }
        func value(_ line: String, key: String) -> String? {
            let prefix = key + "='"
            guard line.hasPrefix(prefix), line.hasSuffix("'") else { return nil }
            let raw = String(line.dropFirst(prefix.count).dropLast())
            let parts = raw.components(separatedBy: "'\\''")
            guard !parts.contains(where: { $0.contains("'") }) else { return nil }
            let path = parts.joined(separator: "'")
            return valid(path) ? path : nil
        }
        guard valid(lines[0]), let status = value(lines[1], key: "STATUS"),
              let lists = value(lines[2], key: "LISTS") else { return nil }
        binary = lines[0]
        self.status = status
        self.lists = lists
    }
}

public struct LinuxPackageSnapshot: Sendable {
    public internal(set) var aptPaths: LinuxAPTPaths? = nil
    public let peer: LinuxSSHIdentity
    public let operation: LinuxPackageOperation
    public let schema: Int
    public let cli: LinuxCLIIdentity
    public let receivedAt: Date
    public let packages: [LinuxPackageRow]
    public let summary: LinuxCheckSummary?
    public let wireOutput: Data?
}

struct LinuxCapabilities: Decodable {
    let handshakeVersion: Int
    let platform: String
    let backend: String
    let version: String
    let build: String
    let channel: String
    let operations: [String: [Int]]
    let queryCache: Bool?
    let manualOnly: Bool?

    func validate() throws {
        guard handshakeVersion == 1, platform == "linux", backend == "apt",
              !version.isEmpty, !build.isEmpty, !channel.isEmpty else {
            throw RemoteLinuxError.incompatibleHandshake
        }
    }

    func schema(for operation: LinuxPackageOperation) throws -> Int {
        try validate()
        let offered = operations[operation.rawValue] ?? []
        guard offered.contains(LinuxPackageOperation.schema) else {
            throw RemoteLinuxError.unsupportedSchema(operation, offered)
        }
        return LinuxPackageOperation.schema
    }
}

// Foundation accepts trailing commas even with allowsJSON5 disabled. Keep
// the wire contract strict when the CLI forwards the original validated bytes.
enum LinuxWireJSON {
    static func isUTF8WithoutTrailingCommas(_ data: Data) -> Bool {
        guard String(data: data, encoding: .utf8) != nil else { return false }
        var inString = false
        var escaped = false
        var last: UInt8 = 0
        for byte in data {
            if inString {
                if escaped { escaped = false }
                else if byte == 92 { escaped = true }
                else if byte == 34 { inString = false; last = byte }
                continue
            }
            switch byte {
            case 9, 10, 13, 32: continue
            case 34: inString = true
            case 93 where last == 44, 125 where last == 44: return false
            default: break
            }
            last = byte
        }
        return true
    }
}

/// Holds an unpublished response while SSH is draining stdout. The caller can
/// take it only after SSH exits successfully. ChildProcess calls receive serially.
final class LinuxPackageResponse: @unchecked Sendable {
    private struct Header: Codable {
        let schemaVersion: Int
        let platform: String
        let command: LinuxPackageOperation
    }

    private struct RecordKind: Decodable {
        let type: String?

        enum CodingKeys: String, CodingKey { case type }

        init(from decoder: Decoder) throws {
            let fields = try decoder.container(keyedBy: CodingKeys.self)
            type = fields.contains(.type) ? try fields.decode(String.self, forKey: .type) : nil
        }
    }

    static let maximumBytes = 16 * 1024 * 1024
    private static let maximumLineBytes = 1024 * 1024
    private let operation: LinuxPackageOperation
    private let schema: Int
    private let lock = NSLock()
    private let decoder = JSONDecoder()
    private var pending = Data()
    private var failure: RemoteLinuxError?
    private var hasHeader = false
    private var packages: [LinuxPackageRow] = []
    private var ids: Set<LinuxPackageID> = []
    private var summary: LinuxCheckSummary?
    private var receivedBytes = 0

    init(_ operation: LinuxPackageOperation, schema: Int) {
        self.operation = operation
        self.schema = schema
    }

    func receive(_ chunk: Data) {
        lock.withLock {
            guard failure == nil else { return }
            receivedBytes += chunk.count
            guard receivedBytes <= Self.maximumBytes else {
                failure = .outputLimit
                return
            }
            do {
                var remaining = chunk[...]
                while let newline = remaining.firstIndex(of: 10) {
                    try append(remaining[..<newline])
                    try readLine()
                    pending.removeAll(keepingCapacity: true)
                    remaining = remaining[remaining.index(after: newline)...]
                }
                try append(remaining)
            } catch let error as RemoteLinuxError {
                failure = error
            } catch {
                failure = .invalidResponse
            }
        }
    }

    private func append(_ bytes: Data) throws {
        guard pending.count + bytes.count <= Self.maximumLineBytes else {
            throw RemoteLinuxError.outputLimit
        }
        pending.append(bytes)
    }

    private func readLine() throws {
        guard summary == nil, LinuxWireJSON.isUTF8WithoutTrailingCommas(pending) else {
            throw RemoteLinuxError.invalidResponse
        }
        if !hasHeader {
            let header = try decoder.decode(Header.self, from: pending)
            guard header.platform == "linux", header.command == operation,
                  header.schemaVersion == schema else {
                throw RemoteLinuxError.invalidResponse
            }
            hasHeader = true
            return
        }
        if let type = try decoder.decode(RecordKind.self, from: pending).type {
            guard operation == .check, type == "summary" else {
                throw RemoteLinuxError.invalidResponse
            }
            let value = try decoder.decode(LinuxCheckSummary.self, from: pending)
            let indexes = value.repositories.lazy.flatMap(\.indexes)
            let present = indexes.contains { $0.file?.isEmpty == false }
            let missing = indexes.contains { $0.file?.isEmpty != false }
            let coverage: LinuxCheckSummary.Coverage = present ? (missing ? .partial : .complete) : .none
            guard value.indexCoverage == coverage, let checked = Self.date(value.checkedAt),
                  value.repositories.allSatisfy({ repository in
                      if let date = repository.date, Self.date(date) == nil { return false }
                      guard let until = repository.validUntil else { return !repository.expired }
                      guard let expiration = Self.date(until) else { return false }
                      return repository.expired == (checked >= expiration)
                  }),
                  !value.complete || (value.indexCoverage == .complete
                                      && value.unresolvedPackages.isEmpty
                                      && !value.repositories.contains(where: \.expired)) else {
                throw RemoteLinuxError.invalidResponse
            }
            summary = value
            return
        }
        let row = try decoder.decode(LinuxPackageRow.self, from: pending)
        if operation == .check, row.candidateVersion == nil || row.candidateSources == nil {
            throw RemoteLinuxError.invalidResponse
        }
        guard row.architecture.wholeMatch(of: /[a-z0-9][a-z0-9-]*/) != nil,
              row.name.wholeMatch(of: /[a-z0-9][a-z0-9+.-]*/) != nil,
              ids.insert(row.id).inserted else { throw RemoteLinuxError.invalidResponse }
        packages.append(row)
    }

    private static func date(_ value: String) -> Date? {
        (try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(value))
            ?? (try? Date.ISO8601FormatStyle().parse(value))
    }

    func finish(cli: LinuxCLIIdentity, peer: LinuxSSHIdentity, wireOutput: Data? = nil) throws -> LinuxPackageSnapshot {
        try lock.withLock {
            if let failure { throw failure }
            guard pending.isEmpty, hasHeader, operation == .list || summary != nil else {
                throw RemoteLinuxError.invalidResponse
            }
            return LinuxPackageSnapshot(peer: peer, operation: operation, schema: schema, cli: cli,
                                        receivedAt: .now, packages: packages, summary: summary, wireOutput: wireOutput)
        }
    }
}
