import CryptoKit
import Foundation

enum CLIIdentityToken {
    static func random() -> String {
        SymmetricKey(size: .bits256).withUnsafeBytes { hex($0) }
    }

    static func digest(_ value: String) -> String {
        hex(SHA256.hash(data: Data(value.utf8)))
    }

    private static func hex(_ bytes: some Sequence<UInt8>) -> String {
        let digits = Array("0123456789abcdef".utf8)
        var result: [UInt8] = []
        result.reserveCapacity(64)
        for byte in bytes {
            result.append(digits[Int(byte >> 4)])
            result.append(digits[Int(byte & 15)])
        }
        return String(decoding: result, as: UTF8.self)
    }
}

/// Sent only on SSH stdin, before the canonical public index. Standalone queries have
/// no device record, so their tokens intentionally cannot be correlated across calls.
struct LinuxObservationRequest: Encodable, Sendable {
    var scanID = CLIIdentityToken.random()
    var scopeSalt = CLIIdentityToken.random()
    var priorRoot: String?
    var objects: [String] = []
    var entries: [String] = []
    var bindings: Bindings?

    struct Bindings: Encodable, Sendable {
        struct Challenge: Encodable, Sendable {
            let token: String
            let salt: String
        }
        var selection: Challenge?
        var objects: [Challenge] = []
    }

    /// The user selects a single direct child. Never include the file name in
    /// the request, command line, saved state or an error.
    func selecting(_ name: String, salt: String) throws -> Self {
        guard !name.isEmpty, name != ".", name != "..", !name.contains("/"), name.utf8.count <= 255,
              name.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) && !$0.properties.isBidiControl })
        else { throw CLIAssociationError.invalidName }
        let token = entryToken(name)
        return Self(scanID: scanID, scopeSalt: scopeSalt, priorRoot: priorRoot, entries: [token],
                    bindings: .init(selection: .init(token: token, salt: salt)))
    }

    func entryToken(_ name: String) -> String {
        CLIIdentityToken.digest("duo-cli-v1\0userBin\0\(scopeSalt)\0\(name)")
    }
}

extension LinuxReleaseFingerprint {
    var artifactID: String { CLIIdentityToken.digest("duo-artifact-v1\0\(sha256)") }
}

extension LinuxPackageSnapshot {
    public func linkCounts(for row: LinuxPackageRow) -> (hardLinks: Int, symlinks: Int)? {
        guard let observations, let key = row.entryID, identifications[key] != nil else { return nil }
        let token = String(decoding: key, as: UTF8.self)
        var hardLinks = 0
        var symlinks = 0
        for entry in observations.rows where entry.objectToken == token {
            if entry.linkKind == .hardLink { hardLinks += 1 }
            if entry.linkKind == .symlink { symlinks += 1 }
        }
        return (hardLinks, symlinks)
    }
}

public struct LinuxScanCoverage: Codable, Sendable {
    public enum State: String, Codable, Sendable { case complete, partial, failed }
    public enum Reason: String, Codable, Sendable {
        case rootUnavailable, rootChanged, entryLimit, hashLimit, unstable, outOfScope, unavailable, unreadable
    }
    let scope: String
    let rootToken: String?
    public let state: State
    public let reasons: [Reason]

    public var explanation: String? {
        guard state != .complete else { return nil }
        if reasons.contains(.rootChanged) { return String(localized: "The CLI folder has changed. Earlier copies could not be checked.") }
        if reasons.contains(.rootUnavailable) { return String(localized: "The CLI folder is unavailable.") }
        if reasons.contains(.entryLimit) || reasons.contains(.hashLimit) {
            return String(localized: "The CLI scan reached its file or size limit.")
        }
        if reasons.contains(.unstable) { return String(localized: "The CLI folder changed during the scan. Try again.") }
        return String(localized: "Some files or links could not be checked within the CLI folder.")
    }

    fileprivate func validate(for request: LinuxObservationRequest, rowCount: Int, unmatched: Int) throws {
        guard scope == "userBin", Set(reasons).count == reasons.count,
              (state == .complete) == reasons.isEmpty else { throw RemoteLinuxError.invalidResponse }
        if let rootToken {
            guard state != .failed, LinuxCLIManifest.isSHA256(rootToken),
                  (request.priorRoot != nil && request.priorRoot != rootToken) == reasons.contains(.rootChanged),
                  !reasons.contains(.rootUnavailable), !reasons.contains(.entryLimit)
            else { throw RemoteLinuxError.invalidResponse }
        } else {
            // An absent optional folder is an empty inventory, never evidence
            // about a previous file or a selected entry.
            guard rowCount == 0, unmatched == 0,
                  state == .failed || (state == .complete && request.objects.isEmpty && request.entries.isEmpty
                                       && request.bindings == nil)
            else { throw RemoteLinuxError.invalidResponse }
        }
    }
}

struct LinuxObservation: Codable, Sendable, Equatable {
    enum LinkKind: String, Codable, Sendable { case regular, hardLink, symlink }
    enum State: String, Codable, Sendable {
        case matched, changed, unreadable, outOfScope, unavailable, unstable, hashLimit, missing
    }

    let objectToken: String?
    let entryToken: String?
    let linkKind: LinkKind?
    let artifactID: String?
    let observation: State
    let contentToken: String?
}

struct LinuxObservations: Sendable {
    let scanID: String
    let coverage: LinuxScanCoverage
    let rows: [LinuxObservation]
    static let maximumBytes = 4 << 20

    private struct Header: Codable {
        let schemaVersion: Int
        let platform: String
        let source: String
        let command: String
        let scanID: String
        let catalogRevision: UInt32
        let catalogDigest: String
        let coverage: LinuxScanCoverage
        let rowCount: Int
        let unmatched: Int
    }

    static func snapshot(_ data: Data, request: LinuxObservationRequest, index: BundledFingerprintIndex,
                         cli: LinuxCLIIdentity, peer: LinuxSSHIdentity, capture: Bool) throws -> LinuxPackageSnapshot {
        let invalid = RemoteLinuxError.invalidResponse
        guard data.count <= maximumBytes, data.last == 10 else { throw invalid }
        let decoder = JSONDecoder()
        let lines = data.dropLast().split(separator: 10, maxSplits: 3 * 4096 + 1, omittingEmptySubsequences: false)
        guard let first = lines.first, first.count <= 2048,
              let header = try? decoder.decode(Header.self, from: first),
              header.platform == "linux", header.command == "list", header.source == "fingerprints",
              header.schemaVersion == 4, header.scanID == request.scanID,
              header.catalogRevision == index.catalogRevision,
              header.catalogDigest == index.catalogDigest,
              (0...4096).contains(header.unmatched), header.rowCount == lines.count - 1,
              header.rowCount <= 4096 + request.entries.count + request.objects.count else { throw invalid }
        try header.coverage.validate(for: request, rowCount: header.rowCount, unmatched: header.unmatched)
        if header.coverage.state == .failed {
            throw RemoteLinuxError.observationFailed(header.coverage)
        }
        let rows = try lines.dropFirst().map { line -> LinuxObservation in
            guard line.count <= 1024, let row = try? decoder.decode(LinuxObservation.self, from: line)
            else { throw invalid }
            return row
        }
        let observations = Self(scanID: header.scanID, coverage: header.coverage, rows: rows)
        var packages = try observations.validate(request: request, index: index, unmatched: header.unmatched)
        let inventory = LinuxFingerprintInventory(indexState: .current, indexRevision: Int(header.catalogRevision),
                                                  unmatched: header.unmatched)
        try inventory.validate(rowCount: packages.count)
        packages.labelFingerprintCopies()
        // Only emit the checked contract. Never forward additional remote fields or SSH input.
        var wire: Data?
        if capture && request.bindings == nil {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            var result = try encoder.encode(header) + Data([10])
            for row in rows {
                result.append(try encoder.encode(row))
                result.append(10)
            }
            wire = result
        }
        return try index.identified(.init(sourceID: "fingerprints", fingerprints: inventory, observations: observations,
                                          peer: peer, operation: .list, schema: 4, cli: cli,
                                          receivedAt: .now, packages: packages, summary: nil, wireOutput: wire))
    }

    private func validate(request: LinuxObservationRequest, index: BundledFingerprintIndex,
                          unmatched: Int) throws -> [LinuxPackageRow] {
        let invalid = RemoteLinuxError.invalidResponse
        let catalog = Dictionary(uniqueKeysWithValues: index.releases.values.map { ($0.artifactID, $0) })
        let targets = Set(request.objects)
        let entries = Set(request.entries)
        let challenged = Set(request.bindings?.objects.map(\.token) ?? [])
        let selection = request.bindings?.selection?.token
        var missing = Set<String>()
        var seen = Set<String>()
        var live = Set<String>()
        var regular = Set<String>()
        var unknown = Set<String>()
        var objects: [String: LinuxObservation] = [:]
        var packages: [LinuxPackageRow] = []
        for row in rows {
            let proofRequired = row.observation == .changed && (
                row.objectToken.map(challenged.contains) == true || (selection != nil && row.entryToken == selection))
            guard row.objectToken.map(LinuxCLIManifest.isSHA256) ?? true,
                  row.entryToken.map(LinuxCLIManifest.isSHA256) ?? true,
                  row.contentToken.map(LinuxCLIManifest.isSHA256) ?? true, proofRequired == (row.contentToken != nil),
                  (row.observation == .matched) == (row.artifactID != nil) else { throw invalid }
            if let entry = row.entryToken, !seen.insert(entry).inserted { throw invalid }
            let tracked = row.objectToken.map(targets.contains) == true || row.entryToken.map(entries.contains) == true
            if row.observation != .matched {
                guard tracked, !coverage.reasons.contains(.rootChanged) else { throw invalid }
            }
            if row.observation == .missing {
                guard coverage.state == .complete, request.priorRoot == coverage.rootToken,
                      (row.objectToken == nil) != (row.entryToken == nil), row.linkKind == nil else { throw invalid }
                if let id = row.objectToken, !missing.insert(id).inserted { throw invalid }
                continue
            }
            guard let entry = row.entryToken else { throw invalid }
            live.insert(entry)
            if let reason = LinuxScanCoverage.Reason(rawValue: row.observation.rawValue) {
                guard coverage.reasons.contains(reason) else { throw invalid }
                if row.objectToken == nil {
                    guard row.linkKind == nil, reason == .unavailable || reason == .outOfScope else { throw invalid }
                    continue
                }
            }
            guard let id = row.objectToken, row.observation != .outOfScope,
                  (row.linkKind == nil) == (row.observation == .unavailable) else { throw invalid }
            if row.linkKind == .regular, !regular.insert(id).inserted { throw invalid }
            if let prior = objects[id] {
                guard prior.artifactID == row.artifactID, prior.observation == row.observation,
                      prior.contentToken == row.contentToken else { throw invalid }
                continue
            }
            objects[id] = row
            guard let artifact = row.artifactID else {
                if row.linkKind != nil { unknown.insert(id) }
                continue
            }
            guard let release = catalog[artifact] else { throw invalid }
            packages.append(.init(name: release.name, architecture: release.architecture,
                                  installedVersion: release.installedVersion, held: false,
                                  candidateVersion: nil, candidateSources: nil,
                                  entryID: Data(id.utf8), fingerprint: release))
        }
        // Each unknown executable needs a direct name. A targeted alias can
        // appear without that name, which still consumes a directory entry.
        let unreported = unmatched - unknown.intersection(regular).count
        guard unknown.count <= unmatched, live.count + unreported <= 4096, missing.isDisjoint(with: objects.keys),
              objects.allSatisfy({ id, row in row.observation != .matched || regular.contains(id) }) else { throw invalid }
        if coverage.state == .complete {
            guard targets.isSubset(of: missing.union(objects.keys)), entries.isSubset(of: seen) else { throw invalid }
        }
        return packages.sorted { $0.itemKey < $1.itemKey }
    }
}
