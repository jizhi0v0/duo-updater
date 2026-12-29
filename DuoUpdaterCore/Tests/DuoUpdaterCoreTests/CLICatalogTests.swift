import CryptoKit
import Darwin
import Foundation
import Testing
@testable import DuoUpdaterCore

@Suite struct CLICatalogTests {
    let root = DuoStateDirectory.testProcessScratchRoot.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    let signer = Curve25519.Signing.PrivateKey()
    var cache: CLICatalogCache { .init(directory: root, publicKey: signer.publicKey.rawRepresentation) }

    let a = String(repeating: "a", count: 64)
    let b = String(repeating: "b", count: 64)
    let c = String(repeating: "c", count: 64)
    var records: [CLIArtifact] {
        [.init(product: .fx, platform: .macOS, architecture: "arm64", version: "1.0", sha256: a,
               size: 1024, publisher: "example/command"),
         .init(product: .graff, platform: .linux, architecture: "aarch64", version: "1.1", sha256: b,
               size: 2048, publisher: "example/tool"),
         .init(product: .obg, platform: .linux, architecture: "x86_64", version: "2.0", sha256: c,
               size: 4096, publisher: "example/obg")]
    }

    func signed(_ revision: UInt32, _ artifacts: [CLIArtifact]? = nil, revoked: [String] = [],
                minimumReader: Int = 1, wrongDigest: Bool = false) throws -> Data {
        let body = artifacts ?? records
        let manifest = CLICatalogManifest(schema: 1, revision: revision, minimumReader: minimumReader,
            digest: try wrongDigest ? a : CLICatalogManifest.digest(body), revoked: revoked)
        let receipt = CLICatalogReceipt(manifest: manifest, signature: try signer.signature(for: manifest.signingBytes()))
        return try CLICatalogManifest.encode(CLICatalogEnvelope(receipt: receipt, artifacts: body))
    }

    @Test func simultaneousFirstHistoryWritersSeePrivatePermissions() async throws {
        for _ in 0..<12 {
            let fresh = CLICatalogCache(directory: root.appending(path: UUID().uuidString), publicKey: cache.publicKey)
            try await withThrowingTaskGroup(of: Bool.self) { group in
                for _ in 0..<12 {
                    group.addTask { try fresh.withCurrent(.bundled) {} }
                }
                for try await published in group { #expect(published) }
            }
        }
        // Never "fix" a pre-existing shared directory to make it pass.
        let shared = root.appending(path: "shared")
        try FileManager.default.createDirectory(at: shared, withIntermediateDirectories: false)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: shared.path)
        let insecure = CLICatalogCache(directory: shared, publicKey: cache.publicKey)
        #expect(throws: CLICatalogError.storage) {
            try insecure.withCurrent(.bundled) { Issue.record("Published into a shared directory") }
        }
        #expect(try FileManager.default.attributesOfItem(atPath: shared.path)[.posixPermissions] as? Int == 0o755)
    }

    @Test func firstInstallAndHistoryPublicationAreSerialized() throws {
        let bundled = try cache.current()
        #expect(try cache.isCurrent(bundled))
        #expect(try cache.revocations().isEmpty)
        #expect(!FileManager.default.fileExists(atPath: root.path))

        // Compete exactly where a history rename runs. A first installer
        // can create the directory, but cannot take its exclusive lock yet.
        let accepted = try cache.withCurrent(bundled) {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            let writer = open(root.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            try #require(writer >= 0)
            defer { close(writer) }
            // Another reader still has access during the history write.
            try #require(flock(writer, LOCK_SH | LOCK_NB) == 0)
            try #require(flock(writer, LOCK_UN) == 0)
            let result = flock(writer, LOCK_EX | LOCK_NB)
            let failure = errno
            #expect(result == -1 && failure == EWOULDBLOCK)
        }
        #expect(accepted)
        #expect(try FileManager.default.contentsOfDirectory(atPath: root.path).isEmpty)
        #expect(try cache.current().latest == nil)
        try cache.install(signed(5))
        #expect(try cache.current().revision == 5)
        let stale = try cache.withCurrent(bundled) {
            Issue.record("A bundled scan published after the first install")
        }
        #expect(!stale)
    }

    @Test func verifiedCatalogOrNoChange() throws {
        let original = try signed(5)
        try cache.install(original)
        let before = try cache.current()
        #expect(before.revision == 5 && before.records.count == 3)
        try cache.install(original)
        var corrupted = try JSONDecoder().decode(CLICatalogEnvelope.self, from: original)
        corrupted.receipt.signature[0] ^= 1
        let other = CLICatalogTests()
        for invalid in [
            try other.signed(6), try CLICatalogManifest.encode(corrupted),
            try signed(6, wrongDigest: true), try signed(6, minimumReader: 2), try signed(6, [records[0]]),
            try signed(6, records + [records[2]]), try signed(6, revoked: [a]),
            try signed(6, revoked: ["short"]), try signed(5, Array(records.dropLast())), try signed(4),
            Data(original.dropLast()), original + Data("{}".utf8)
        ] {
            #expect(throws: Error.self) { try cache.install(invalid) }
            #expect(try cache.current().records == before.records)
        }
        #expect(throws: Error.self) { try cache.install(Data(repeating: 0, count: CLICatalogEnvelope.limit + 1)) }
        #expect(try cache.current().revision == 5)
    }

    @Test func onlyAuthenticatedRecordsWithCompatibleFields() throws {
        try cache.install(signed(5))
        for wrong in [
            CLIArtifact(product: .fx, platform: .macOS, architecture: "aarch64", version: "1.0",
                        sha256: a, size: 1024, publisher: "example/tool"),
            CLIArtifact(product: .fx, platform: .macOS, architecture: "arm64", version: "line\nbreak",
                        sha256: a, size: 1024, publisher: "example/tool"),
            CLIArtifact(product: .fx, platform: .macOS, architecture: "arm64", version: "1.0",
                        sha256: a, size: 1024, publisher: "https://example.invalid")
        ] {
            #expect(throws: Error.self) { try cache.install(signed(6, [wrong] + records.dropFirst())) }
        }
        let unsafe = try signed(6, [records[0], records[1]])
        let payload = try #require(String(data: unsafe, encoding: .utf8))
        let withExtra = payload.replacingOccurrences(of: #""schema":1"#, with: #""schema":1,"endpoint":"ignored""#)
        #expect(throws: Error.self) { try cache.install(Data(withExtra.utf8)) }
        #expect(try cache.current().revision == 5)
    }

    @Test func releaseFieldsAreCheckedOnBothPlatformsThroughoutACatalog() throws {
        let version = "1" + String(repeating: "a", count: 63)
        let owner = String(repeating: "A", count: 100)
        let publisher = owner + "/" + owner
        func replacing(_ entry: CLIArtifact, _ version: String, _ publisher: String) -> CLIArtifact {
            .init(product: entry.product, platform: entry.platform, architecture: entry.architecture,
                  version: version, sha256: entry.sha256, size: entry.size, publisher: publisher)
        }
        let valid = records.map { replacing($0, version, publisher) }
        try cache.install(signed(5, valid))
        #expect(try cache.current().records == valid)
        for i in [0, 2] {
            for (tag, source) in [(version + "0", publisher), ("v1", publisher),
                                  (version, publisher + "x"), (version, "one/two/three")] {
                var invalid = valid
                invalid[i] = replacing(valid[i], tag, source)
                let bytes = try signed(6, invalid)
                #expect(throws: Error.self) { try cache.install(bytes) }
                #expect(try cache.current().revision == 5)
            }
        }
    }

    @Test func fallbackCannotRestoreRevokedFingerprints() throws {
        try cache.install(signed(5))
        let earlier = try cache.current()
        let next = try signed(6, Array(records.dropLast()), revoked: [c])
        try cache.install(next)
        #expect(try !cache.isCurrent(earlier))
        #expect(throws: Error.self) { try cache.install(signed(5)) }
        #expect(throws: Error.self) { try cache.install(signed(7)) }
        try Data("damaged".utf8).write(to: root.appending(path: "catalog-6.json"))
        let fallback = try cache.current()
        #expect(fallback.revision == 5 && fallback.revoked == [c])
        #expect(!fallback.records.contains { $0.sha256 == c })
        #expect(try cache.isCurrent(fallback))
        #expect(throws: Error.self) { try cache.install(signed(5)) }
        try Data().write(to: root.appending(path: "catalog-5.json"))
        let bundled = try cache.current()
        #expect(bundled.records.isEmpty && bundled.revoked == [c] && bundled.revision == 4)
        #expect(try !cache.isCurrent(fallback))
        #expect(try cache.isCurrent(bundled))
        try cache.install(next)
        #expect(try cache.current().revision == 6)
        #expect(try !cache.isCurrent(bundled))
    }

    @Test func incompletePublicationAndIncompatibleState() throws {
        try cache.install(signed(5))
        let state = root.appending(path: "state.json")
        let bytes = try Data(contentsOf: state)
        try signed(6).write(to: root.appending(path: "catalog-6.json"))
        #expect(try cache.current().revision == 5)
        var future = try #require(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
        future["version"] = 99
        let unsupported = try JSONSerialization.data(withJSONObject: future)
        try unsupported.write(to: state)
        #expect(throws: Error.self) { try cache.current() }
        #expect(throws: Error.self) { try cache.install(signed(7)) }
        #expect(try Data(contentsOf: state) == unsupported)
        try bytes.write(to: state, options: .atomic)
        #expect(try cache.current().revision == 5)
        try cache.install(signed(6))
        #expect(try cache.current().records == records)
    }
}
