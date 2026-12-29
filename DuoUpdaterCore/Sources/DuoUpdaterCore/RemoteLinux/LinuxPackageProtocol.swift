import Foundation

public enum LinuxPackageOperation: String, Codable, CaseIterable, Sendable {
    case list, check
}

public struct LinuxPackageID: Codable, Hashable, Sendable {
    public let name: String
    public let architecture: String
    public internal(set) var entryID: Data? = nil
}

public struct LinuxPackageRow: Codable, Identifiable, Sendable {
    public let name: String
    public let architecture: String
    public let installedVersion: String
    public let held: Bool
    public let candidateVersion: String?
    public let candidateSources: [String]?

    public internal(set) var entryID: Data? = nil
    public internal(set) var fingerprint: LinuxReleaseFingerprint? = nil
    /// Local display ordinal for copies of the same release. Never a selection key.
    public internal(set) var fingerprintCopyLabel: String? = nil
    public var itemKey: String { entryID?.base64EncodedString() ?? "\(architecture):\(name)" }

    public var id: LinuxPackageID { LinuxPackageID(name: name, architecture: architecture, entryID: entryID) }
}

/// A file match has no installer or update authority. Multiple copies may share the same digest.
public struct LinuxReleaseFingerprint: Codable, Equatable, Sendable {
    public let publisher: String
    public let sha256: String
    public let size: Int
    let name: String
    let architecture: String
    let installedVersion: String
    let installation: String

    /// Compile once per index. The same field limits apply to the signed
    /// catalog, its Linux projection, and individual schema 3 responses.
    struct Format {
        let name = /[A-Za-z0-9][A-Za-z0-9 .+_-]{0,63}/
        let version = /[0-9][A-Za-z0-9.\-]{0,63}/
        let publisher = /[A-Za-z0-9][A-Za-z0-9._-]{0,99}(?:\/[A-Za-z0-9][A-Za-z0-9._-]{0,99})?/
    }

    func validate(using format: Format = .init()) throws {
        guard installation == "unknown", ["x86_64", "aarch64"].contains(architecture),
              LinuxCLIManifest.isSHA256(sha256), (64...512 * 1024 * 1024).contains(size),
              name.wholeMatch(of: format.name) != nil,
              installedVersion.wholeMatch(of: format.version) != nil,
              publisher.wholeMatch(of: format.publisher) != nil
        else { throw RemoteLinuxError.invalidResponse }
    }
}

public struct LinuxFingerprintInventory: Decodable, Sendable {
    public enum IndexState: String, Decodable, Sendable {
        case current, previous, unavailable
    }
    public let indexState: IndexState
    public let indexRevision: Int?
    public let unmatched: Int

    func validate(rowCount: Int) throws {
        guard (0...4096).contains(unmatched), rowCount <= 4096 - unmatched,
              indexState == .unavailable ? indexRevision == nil && rowCount == 0 : (indexRevision ?? 0) > 0
        else { throw RemoteLinuxError.invalidResponse }
    }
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

    public struct DNF5Issues: Codable, Sendable {
        public let staleRepositories: [String]
        public let unmatchedPackages: [String]
    }
    public let dnf5: DNF5Issues?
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
    public let sourceID: String
    public internal(set) var aptPaths: LinuxAPTPaths? = nil
    public internal(set) var fingerprints: LinuxFingerprintInventory? = nil
    var observations: LinuxObservations? = nil
    public var observationCoverage: LinuxScanCoverage? { observations?.coverage }
    /// Set locally after the response has been checked against the selected index.
    public internal(set) var identifications: [Data: CLIIdentification] = [:]
    public let peer: LinuxSSHIdentity
    public let operation: LinuxPackageOperation
    public let schema: Int
    public let cli: LinuxCLIIdentity
    public let receivedAt: Date
    public let packages: [LinuxPackageRow]
    public let summary: LinuxCheckSummary?
    public let wireOutput: Data?
}

public struct LinuxPackageSource: Decodable, Identifiable, Sendable {
    public let id: String
    public let group: String
    let operations: [String: [Int]]

    /// A display group for a verified Linux CLI without any package sources.
    public static let unavailable = Self(id: "linux", group: "Linux", operations: [:])
    public static let legacy = Self(id: "apt", group: "APT", operations: ["list": [1], "check": [1]])

    public var isFingerprintSource: Bool { id == "fingerprints" }

    public func supports(_ operation: LinuxPackageOperation) -> Bool {
        (!isFingerprintSource || operation == .list) && operations[operation.rawValue] != nil
    }

    func schema(for operation: LinuxPackageOperation, directed: Bool) throws -> Int {
        let offered = operations[operation.rawValue] ?? []
        if isFingerprintSource && (!directed || operation != .list) { throw RemoteLinuxError.unavailableSource }
        let required = isFingerprintSource ? 3 : (directed ? 2 : 1)
        guard offered.contains(required) else {
            throw RemoteLinuxError.unsupportedSchema(operation, required: required, offered: offered)
        }
        return required
    }
}

struct LinuxSourceQuery: Sendable {
    let source: LinuxPackageSource
    let operation: LinuxPackageOperation

    static func plan(_ sources: [LinuxPackageSource], operations: [LinuxPackageOperation],
                     includeFingerprints: Bool = false) -> [Self] {
        sources.filter { includeFingerprints || !$0.isFingerprintSource }.flatMap { source in
            operations.filter(source.supports).map { Self(source: source, operation: $0) }
        }
    }
}

private struct LinuxSourceDirectory: Decodable {
    let version: Int
    let sources: [LinuxPackageSource]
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
    let fingerprintIndexStdin: Bool?
    let fingerprintObservations: [Int]?
    let fingerprintBindings: [Int]?

    var supportsBindings: Bool { supportsObservations && fingerprintBindings?.contains(1) == true }

    var supportsObservations: Bool {
        indexFlag != nil && fingerprintObservations?.contains(4) == true && sources.contains(where: \.isFingerprintSource)
    }

    var indexFlag: String? {
        guard directed, channel == "ci" || channel == "development" else { return nil }
        if fingerprintIndexStdin == true { return "--index-stdin" }
        return nil
    }

    private let directory: LinuxSourceDirectory?
    var directed: Bool { directory != nil }
    var sources: [LinuxPackageSource] {
        advertised.filter { source in
            (!source.isFingerprintSource || (indexFlag != nil && source.operations == ["list": [3]]))
                && LinuxPackageOperation.allCases.contains(where: source.supports)
        }
    }
    private var advertised: [LinuxPackageSource] {
        directory?.sources ?? [.init(id: "apt", group: "APT", operations: operations)]
    }

    private enum CodingKeys: CodingKey {
        case fingerprintObservations, fingerprintBindings
        case handshakeVersion, platform, backend, version, build, channel, operations, queryCache, manualOnly, directory, fingerprintIndexStdin
    }

    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        handshakeVersion = try fields.decode(Int.self, forKey: .handshakeVersion)
        platform = try fields.decode(String.self, forKey: .platform)
        backend = try fields.decode(String.self, forKey: .backend)
        version = try fields.decode(String.self, forKey: .version)
        build = try fields.decode(String.self, forKey: .build)
        channel = try fields.decode(String.self, forKey: .channel)
        operations = try fields.decode([String: [Int]].self, forKey: .operations)
        queryCache = try fields.decodeIfPresent(Bool.self, forKey: .queryCache)
        manualOnly = try fields.decodeIfPresent(Bool.self, forKey: .manualOnly)
        fingerprintIndexStdin = try fields.decodeIfPresent(Bool.self, forKey: .fingerprintIndexStdin)
        fingerprintObservations = try? fields.decode([Int].self, forKey: .fingerprintObservations)
        fingerprintBindings = try? fields.decode([Int].self, forKey: .fingerprintBindings)
        // Only absence means a legacy CLI. A present null directory is corrupt.
        directory = fields.contains(.directory) ? try fields.decode(LinuxSourceDirectory.self, forKey: .directory) : nil
    }

    func validate() throws {
        guard handshakeVersion == 1, platform == "linux",
              !version.isEmpty, !build.isEmpty, !channel.isEmpty else {
            throw RemoteLinuxError.incompatibleHandshake
        }
        if backend == "none", directory?.version == 1, advertised.isEmpty, operations.isEmpty {
            return
        }
        // A future optional inventory capability must not invalidate an otherwise empty host.
        let inventoryOnly = directed && operations.isEmpty && (
            (backend == "none" && sources.isEmpty && advertised.contains(where: \.isFingerprintSource))
                || ((backend == "none" || backend == "fingerprints") && sources.count == 1 && sources[0].isFingerprintSource)
        )
        guard backend == "apt" || (backend == "dnf5" && directed && sources.contains { $0.id == "dnf5" }) || inventoryOnly,
              (directory?.version ?? 1) == 1, (1...32).contains(advertised.count), inventoryOnly || !sources.isEmpty,
              Set(advertised.map(\.id)).count == advertised.count,
              advertised.allSatisfy({ source in
                  source.id.wholeMatch(of: /[a-z][a-z0-9_-]{0,63}/) != nil
                      && source.group.wholeMatch(of: /[A-Za-z0-9][A-Za-z0-9 .+_-]{0,63}/) != nil
                      && !source.operations.isEmpty
                      && source.operations.values.allSatisfy { !$0.isEmpty && $0.allSatisfy { $0 > 0 } }
              }) else { throw RemoteLinuxError.incompatibleHandshake }
    }

    func source(_ id: String?) throws -> LinuxPackageSource {
        guard let source = sources.first(where: { $0.id == (id ?? backend) }),
              !source.isFingerprintSource || id != nil else { throw RemoteLinuxError.unavailableSource }
        return source
    }

    func schema(for operation: LinuxPackageOperation) throws -> Int {
        try validate()
        let apt = LinuxPackageSource(id: "apt", group: "APT", operations: operations)
        return try apt.schema(for: operation, directed: false)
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
        let source: String?
        let rowCount: Int?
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
    private let sourceID: String
    private var rowCount: Int?
    private var ids: Set<String> = []
    private var fingerprints: LinuxFingerprintInventory?
    private var releases: [String: LinuxReleaseFingerprint] = [:]
    private var summary: LinuxCheckSummary?
    private var receivedBytes = 0

    init(_ operation: LinuxPackageOperation, schema: Int, sourceID: String = "apt") {
        self.sourceID = sourceID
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
                  header.schemaVersion == schema, (sourceID == "fingerprints") == (schema == 3) else {
                throw RemoteLinuxError.invalidResponse
            }
            if schema == 2 || schema == 3 {
                guard header.source == sourceID, let count = header.rowCount, count >= 0 else {
                    throw RemoteLinuxError.invalidResponse
                }
                rowCount = count
                if schema == 3 {
                    guard operation == .list else { throw RemoteLinuxError.invalidResponse }
                    let inventory = try decoder.decode(LinuxFingerprintInventory.self, from: pending)
                    try inventory.validate(rowCount: count)
                    fingerprints = inventory
                }
            }
            hasHeader = true
            return
        }
        if let type = try decoder.decode(RecordKind.self, from: pending).type {
            guard operation == .check, type == "summary" else {
                throw RemoteLinuxError.invalidResponse
            }
            if sourceID != "apt" {
                struct Check: Decodable {
                    let checkedAt: String
                    let complete: Bool
                    let dnf5: LinuxCheckSummary.DNF5Issues?
                }
                let value = try decoder.decode(Check.self, from: pending)
                guard Self.date(value.checkedAt) != nil else { throw RemoteLinuxError.invalidResponse }
                if let issues = value.dnf5 {
                    guard sourceID == "dnf5", !value.complete,
                          !issues.staleRepositories.isEmpty || !issues.unmatchedPackages.isEmpty else {
                        throw RemoteLinuxError.invalidResponse
                    }
                }
                summary = LinuxCheckSummary(type: type, checkedAt: value.checkedAt, indexCoverage: .none,
                                            complete: value.complete, unresolvedPackages: [], repositories: [],
                                            dnf5: value.dnf5)
                return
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
        if sourceID != "apt" {
            if sourceID == "fingerprints" {
                try readFingerprint()
                return
            }
            struct Item: Decodable {
                let entryID: String
                let architecture: String?
                let name: String
                let installedVersion: String
                let candidateVersion: String?
            }
            let item = try decoder.decode(Item.self, from: pending)
            if sourceID == "dnf5" {
                guard let arch = item.architecture, !arch.isEmpty,
                      item.entryID.utf8.elementsEqual("\(item.name)|\(arch)|\(item.installedVersion)".utf8) else {
                    throw RemoteLinuxError.invalidResponse
                }
            }
            // Swift String equality normalizes Unicode. Source IDs within a response are opaque bytes.
            let key = Data(item.entryID.utf8)
            guard !key.isEmpty, !item.name.isEmpty, !item.installedVersion.isEmpty,
                  operation == .list ? item.candidateVersion == nil : item.candidateVersion?.isEmpty == false,
                  ids.insert(key.base64EncodedString()).inserted else { throw RemoteLinuxError.invalidResponse }
            packages.append(LinuxPackageRow(name: item.name, architecture: item.architecture ?? "", installedVersion: item.installedVersion,
                                            held: false, candidateVersion: item.candidateVersion, candidateSources: nil,
                                            entryID: key))
            return
        }
        let row = try decoder.decode(LinuxPackageRow.self, from: pending)
        if operation == .check, row.candidateVersion == nil || row.candidateSources == nil {
            throw RemoteLinuxError.invalidResponse
        }
        guard row.entryID == nil, row.fingerprint == nil, row.fingerprintCopyLabel == nil, !row.installedVersion.isEmpty,
              operation == .list ? row.candidateVersion == nil : row.candidateVersion?.isEmpty == false,
              row.architecture.wholeMatch(of: /[a-z0-9][a-z0-9-]*/) != nil,
              row.name.wholeMatch(of: /[a-z0-9][a-z0-9+.-]*/) != nil,
              ids.insert(row.itemKey).inserted else { throw RemoteLinuxError.invalidResponse }
        packages.append(row)
    }

    private func readFingerprint() throws {
        struct Copy: Decodable {
            let entryID: String
            let candidateVersion: String?
            let candidateSources: [String]?
            let held: Bool?
        }
        let copy = try decoder.decode(Copy.self, from: pending)
        let release = try decoder.decode(LinuxReleaseFingerprint.self, from: pending)
        try release.validate()
        guard fingerprints != nil, LinuxCLIManifest.isSHA256(copy.entryID), ids.insert(copy.entryID).inserted,
              copy.candidateVersion == nil, copy.candidateSources == nil, copy.held == nil,
              releases[release.sha256].map({ $0 == release }) ?? true
        else { throw RemoteLinuxError.invalidResponse }
        releases[release.sha256] = release
        packages.append(LinuxPackageRow(name: release.name, architecture: release.architecture,
            installedVersion: release.installedVersion, held: false, candidateVersion: nil, candidateSources: nil,
            entryID: Data(copy.entryID.utf8), fingerprint: release))
    }

    private static func date(_ value: String) -> Date? {
        (try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(value))
            ?? (try? Date.ISO8601FormatStyle().parse(value))
    }

    // Never relay unknown remote fields through the CLI's JSON output.
    private func inventoryWire(_ inventory: LinuxFingerprintInventory) throws -> Data {
        func line(_ object: [String: Any]) throws -> Data {
            try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes]) + Data([10])
        }
        var data = try line(["platform": "linux", "source": sourceID, "command": operation.rawValue,
                             "schemaVersion": schema, "rowCount": packages.count, "unmatched": inventory.unmatched,
                             "indexState": inventory.indexState.rawValue, "indexRevision": inventory.indexRevision as Any])
        for row in packages {
            guard let item = row.fingerprint, let entry = row.entryID else { throw RemoteLinuxError.invalidResponse }
            data += try line(["entryID": String(decoding: entry, as: UTF8.self), "name": item.name,
                              "architecture": item.architecture, "installedVersion": item.installedVersion,
                              "installation": item.installation, "publisher": item.publisher,
                              "sha256": item.sha256, "size": item.size])
        }
        return data
    }

    func finish(cli: LinuxCLIIdentity, peer: LinuxSSHIdentity, wireOutput: Data? = nil) throws -> LinuxPackageSnapshot {
        try lock.withLock {
            if let failure { throw failure }
            guard pending.isEmpty, hasHeader, rowCount == nil || rowCount == packages.count, operation == .list || summary != nil else {
                throw RemoteLinuxError.invalidResponse
            }
            var output = wireOutput
            if let fingerprints {
                if wireOutput != nil { output = try inventoryWire(fingerprints) }
                packages.labelFingerprintCopies()
            }
            return LinuxPackageSnapshot(sourceID: sourceID, fingerprints: fingerprints, peer: peer, operation: operation, schema: schema, cli: cli,
                                        receivedAt: .now, packages: packages, summary: summary, wireOutput: output)
        }
    }
}

extension Array where Element == LinuxPackageRow {
    mutating func labelFingerprintCopies() {
        let copies = Dictionary(grouping: indices) { self[$0].fingerprint?.sha256 }
        for group in copies.values where group.count > 1 {
            let ordered = group.sorted { self[$0].itemKey < self[$1].itemKey }
            for (offset, index) in ordered.enumerated() {
                self[index].fingerprintCopyLabel = "#\(offset + 1)"
            }
        }
    }
}
