import CryptoKit
import Foundation

/// Narrow Linux distribution profile. No delegated targets, arbitrary URLs or executable content.
enum FingerprintTrust {
    static let invalid = RemoteLinuxError.invalidManifest
    static let metadataLimit = 256 << 10
    static let indexLimit = 8 << 20

    static func hash(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    static func bytes(_ hex: String, count: Int) throws -> Data {
        let chars = Array(hex.utf8)
        guard chars.count == count * 2 else { throw invalid }
        func digit(_ byte: UInt8) throws -> UInt8 {
            switch byte {
            case 48...57: byte - 48
            case 97...102: byte - 87
            default: throw invalid
            }
        }
        return try Data(stride(from: 0, to: chars.count, by: 2).map {
            try digit(chars[$0]) << 4 | digit(chars[$0 + 1])
        })
    }

    static func canonical<T: Encodable>(_ value: T) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(value)
    }

    /// Metadata uses printable ASCII without escapes. These bytes also match TUF canonical JSON.
    /// Round-tripping the complete envelope rejects duplicate fields and unknown extensions.
    static func decode<T: Codable>(_ type: T.Type, _ raw: Data, newline: Bool = false) throws -> T {
        let value = try JSONDecoder().decode(type, from: raw)
        var expected = try canonical(value)
        guard expected.allSatisfy({ (32...126).contains($0) && $0 != 92 }) else { throw invalid }
        if newline { expected.append(10) }
        guard expected == raw else { throw invalid }
        return value
    }

    struct Signature: Codable {
        let keyid: String
        let sig: String
    }

    struct PublicKey: Codable {
        struct Value: Codable { let `public`: String }
        let keytype: String
        let scheme: String
        let keyval: Value

        func key() throws -> Curve25519.Signing.PublicKey {
            try .init(rawRepresentation: bytes(keyval.public, count: 32))
        }
    }

    struct Policy: Codable, Equatable {
        let keyids: [String]
        let threshold: Int

        static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.threshold == rhs.threshold && Set(lhs.keyids) == Set(rhs.keyids)
        }
    }

    struct Link: Codable {
        struct Hashes: Codable { let sha256: String }
        let version: UInt32?
        let length: Int
        let hashes: Hashes

        func check(_ raw: Data) throws {
            guard length == raw.count, hash(raw) == hashes.sha256 else { throw invalid }
        }
    }

    struct Body: Codable {
        let _type: String
        let expires: String
        let spec_version: String
        let version: UInt32
        var consistent_snapshot: Bool?
        var keys: [String: PublicKey]?
        var roles: [String: Policy]?
        var meta: [String: Link]?
        var targets: [String: Link]?

        func expiry() throws -> Date {
            guard let date = try? Date(expires, strategy: .iso8601), date.ISO8601Format() == expires else {
                throw invalid
            }
            return date
        }

        func checkRoot(assignments: inout [String: String]) throws {
            // The pinned initial root selects either the staged quorum or a dedicated release key.
            let release = roles?["targets"]?.keyids.count == 1 ? (1, 1) : (3, 2)
            let policy = ["root": (3, 2), "targets": release, "snapshot": (1, 1), "timestamp": (1, 1)]
            guard _type == "root", consistent_snapshot == true, let keys, let roles,
                  roles.count == policy.count, meta == nil, targets == nil else { throw invalid }
            var used = Set<String>()
            for (name, (count, threshold)) in policy {
                guard let role = roles[name], role.threshold == threshold, role.keyids.count == count else {
                    throw invalid
                }
                for id in role.keyids {
                    guard let key = keys[id], used.insert(id).inserted,
                          key.keytype == "ed25519", key.scheme == "ed25519",
                          try hash(canonical(key)) == id, assignments[id, default: name] == name
                    else { throw invalid }
                    _ = try key.key()
                    assignments[id] = name
                }
            }
            guard keys.count == used.count else { throw invalid }
        }

        func child(_ name: String) throws -> Link {
            guard meta?.count == 1, let file = meta?[name + ".json"],
                  let version = file.version, version > 0, (1...metadataLimit).contains(file.length),
                  LinuxCLIManifest.isSHA256(file.hashes.sha256) else { throw invalid }
            return file
        }

        func catalog() throws -> (revision: UInt32, file: Link) {
            guard targets?.count == 1, let (path, file) = targets?.first, file.version == nil,
                  (1...4096).contains(file.length), LinuxCLIManifest.isSHA256(file.hashes.sha256),
                  let capture = path.wholeMatch(of: /linux\/v1\/r([1-9][0-9]{0,9})\/manifest\.json/),
                  let revision = UInt32(capture.1), revision >= 2 else { throw invalid }
            return (revision, file)
        }
    }

    struct Envelope: Codable {
        let signed: Body
        let signatures: [Signature]

        static func parse(_ data: Data, role: String) throws -> Self {
            guard data.count <= metadataLimit else { throw invalid }
            let value = try decode(Self.self, data)
            let body = value.signed
            guard body._type == role, body.version > 0,
                  body.spec_version.wholeMatch(of: /1\.[0-9]+\.[0-9]+/) != nil,
                  (1...6).contains(value.signatures.count),
                  Set(value.signatures.map(\.keyid)).count == value.signatures.count else { throw invalid }
            _ = try body.expiry()
            if role != "root" {
                guard body.consistent_snapshot == nil, body.keys == nil, body.roles == nil,
                      (role == "targets") == (body.targets != nil),
                      (role == "targets") == (body.meta == nil) else { throw invalid }
            }
            return value
        }

        /// Rotation requires independent authorization by both the old and the new root.
        func verify(under authorities: [Body]) throws {
            let payload = try canonical(signed)
            var verified = Set<String>()
            for root in authorities {
                guard let policy = root.roles?[signed._type] else { throw invalid }
                var count = 0
                for signature in signatures where policy.keyids.contains(signature.keyid) {
                    guard let key = root.keys?[signature.keyid],
                          try key.key().isValidSignature(bytes(signature.sig, count: 64), for: payload)
                    else { throw invalid }
                    verified.insert(signature.keyid)
                    count += 1
                }
                guard count >= policy.threshold else { throw invalid }
            }
            guard verified.count == signatures.count else { throw invalid }
        }
    }

    struct Descriptor: Codable {
        struct Slot: Codable {
            let size: Int
            let sha256: String
        }
        let format: String
        let revision: UInt32
        let indexes: [String: Slot]

        func slot(_ name: String) throws -> Slot {
            guard format == "duo-cli-fingerprints/linux/v1", indexes.count == 2,
                  let file = indexes[name], (1...indexLimit).contains(file.size),
                  LinuxCLIManifest.isSHA256(file.sha256) else { throw invalid }
            return file
        }
    }

    struct Entry: Codable, Equatable {
        let arch: String
        let name: String
        let publisher: String
        let sha256: String
        let size: Int
        let version: String

        var release: LinuxReleaseFingerprint {
            .init(publisher: publisher, sha256: sha256, size: size, name: name,
                  architecture: arch, installedVersion: version, installation: "unknown")
        }
    }

    struct Index: Codable {
        let schema: Int
        let revision: UInt32
        let entries: [Entry]

        static func checked(_ data: Data, revision: UInt32) throws -> Self {
            guard data.count <= indexLimit else { throw invalid }
            let index = try decode(Self.self, data, newline: true)
            guard index.schema == 1, index.revision == revision, !index.entries.isEmpty,
                  Set(index.entries.map(\.sha256)).count == index.entries.count else { throw invalid }
            for entry in index.entries { try entry.release.validate() }
            return index
        }
    }
}
