import CryptoKit
import Foundation
import Testing
@testable import DuoUpdaterCore

private typealias Trust = FingerprintTrust
private let start = Date(timeIntervalSince1970: 1_800_000_000)
private let expiry = start.addingTimeInterval(86_400).ISO8601Format()

private struct Authority {
    typealias Key = Curve25519.Signing.PrivateKey
    let root: Data
    let keys: [String: [Key]]

    static func record(_ key: Key) -> Trust.PublicKey {
        let raw = key.publicKey.rawRepresentation.map { String(format: "%02x", $0) }.joined()
        return .init(keytype: "ed25519", scheme: "ed25519", keyval: .init(public: raw))
    }

    static func sign(_ body: Trust.Body, using keys: [Key]) throws -> Data {
        let data = try Trust.canonical(body)
        let signatures = try keys.map { key in
            let id = try Trust.hash(Trust.canonical(record(key)))
            let signature = try key.signature(for: data).map { String(format: "%02x", $0) }.joined()
            return Trust.Signature(keyid: id, sig: signature)
        }
        return try Trust.canonical(Trust.Envelope(signed: body, signatures: signatures))
    }

    init(after old: Authority? = nil, skipOldQuorum: Bool = false, rotateOnly: String? = nil,
         targetCount: Int = 3) throws {
        var keys = [String: [Key]]()
        var publicKeys = [String: Trust.PublicKey]()
        var policies = [String: Trust.Policy]()
        for (role, count) in ["root": 3, "targets": targetCount, "snapshot": 1, "timestamp": 1] {
            let previous = rotateOnly != nil && role != rotateOnly ? old?.keys[role] : nil
            let signers = previous ?? (0..<count).map { _ in Key() }
            keys[role] = signers
            let ids = try signers.map { key in
                let record = Self.record(key)
                let id = try Trust.hash(Trust.canonical(record))
                publicKeys[id] = record
                return id
            }
            policies[role] = .init(keyids: ids, threshold: min(count, 2))
        }
        self.keys = keys
        let body = Trust.Body(_type: "root", expires: expiry, spec_version: "1.0.31",
                              version: old == nil ? 1 : 2, consistent_snapshot: true,
                              keys: publicKeys, roles: policies)
        let prior = skipOldQuorum || rotateOnly != nil ? [] : Array((old?.keys["root"] ?? []).prefix(2))
        root = try Self.sign(body, using: prior + Array(keys["root"]!.prefix(2)))
    }

    func mirror(_ revision: UInt32, serial: UInt32, replacing: Bool = false,
                timestamp: UInt32? = nil, targetSignatures: Int = 2, changeAddition: Bool = false,
                shortened: Bool = false, currentCount: UInt32? = nil) throws -> [String: Data] {
        var objects = [String: Data]()
        let version = try Trust.Envelope.parse(root, role: "root").signed.version
        objects["\(version).root.json"] = root
        let folder = "linux/v1/r\(revision)/"
        var slots = [String: Trust.Descriptor.Slot]()
        for (name, number) in [("current", revision), ("previous", revision - 1)] {
            let length = name == "current" ? (currentCount ?? (shortened ? number - 2 : number)) : number
            let entries = (1...length).map { i in
                Trust.Entry(arch: "aarch64", name: replacing && i == 1 ? "Changed" : "Tool",
                            publisher: "vendor/tool", sha256: Trust.hash(Data(String(i).utf8)),
                            size: changeAddition && i == 4 ? 129 : 128, version: "1.0.\(i)")
            }
            let data = try Trust.canonical(Trust.Index(schema: 1, revision: number, entries: entries)) + Data([10])
            let digest = Trust.hash(data)
            objects[folder + digest + "." + name + ".json"] = data
            slots[name] = .init(size: data.count, sha256: digest)
        }
        let descriptor = Trust.Descriptor(format: "duo-cli-fingerprints/linux/v1", revision: revision, indexes: slots)
        let manifest = try Trust.canonical(descriptor) + Data([10])
        objects[folder + Trust.hash(manifest) + ".manifest.json"] = manifest
        func link(_ raw: Data, version: UInt32?) -> Trust.Link {
            .init(version: version, length: raw.count, hashes: .init(sha256: Trust.hash(raw)))
        }
        let targets = try Self.sign(.init(_type: "targets", expires: expiry, spec_version: "1.0.31",
                                          version: serial, targets: [folder + "manifest.json": link(manifest, version: nil)]),
                                    using: Array(keys["targets"]!.prefix(targetSignatures)))
        objects["\(serial).targets.json"] = targets
        let snapshot = try Self.sign(.init(_type: "snapshot", expires: expiry, spec_version: "1.0.31",
                                           version: serial, meta: ["targets.json": link(targets, version: serial)]),
                                     using: keys["snapshot"]!)
        objects["\(serial).snapshot.json"] = snapshot
        objects["timestamp.json"] = try Self.sign(.init(_type: "timestamp", expires: expiry, spec_version: "1.0.31",
                                                        version: timestamp ?? serial,
                                                        meta: ["snapshot.json": link(snapshot, version: serial)]),
                                                  using: keys["timestamp"]!)
        return objects
    }
}

private actor Mirror {
    var files: [String: Data]
    var requests: [String] = []

    init(_ files: [String: Data]) { self.files = files }
    func replace(_ files: [String: Data]) { self.files = files }
    func fetch(_ path: String, limit: Int) async throws -> Data? {
        requests.append(path)
        return files[path]
    }
}

private struct Fixture {
    let signer: Authority
    let repo: FingerprintRepository
    let mirror: Mirror
    let folder: URL
    let initial: [String: Data]

    init(targetCount: Int = 3) throws {
        signer = try Authority(targetCount: targetCount)
        initial = try signer.mirror(3, serial: 1)
        mirror = Mirror(initial)
        folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let pin = Trust.hash(initial.first { $0.key.hasSuffix(".manifest.json") }!.value)
        let digest = Trust.hash(initial.first { $0.key.hasSuffix(".current.json") }!.value)
        repo = .init(directory: folder, bootstrap: .init(root: Trust.hash(signer.root), revision: 3, pin: pin,
                                                        current: digest, count: 3), fetch: mirror.fetch, clock: { start })
    }

    func build(_ objects: [String: Data]) throws -> FingerprintRepository {
        let manifest = try #require(objects.first { $0.key.hasSuffix(".manifest.json") }?.value)
        let data = try #require(objects.first { $0.key.hasSuffix(".current.json") }?.value)
        let index = try JSONDecoder().decode(Trust.Index.self, from: data)
        return .init(directory: folder, bootstrap: .init(root: Trust.hash(signer.root), revision: index.revision,
                                                      pin: Trust.hash(manifest), current: Trust.hash(data),
                                                      count: index.entries.count),
                     fetch: mirror.fetch, clock: { start })
    }

    func state() throws -> FingerprintRepository.State {
        try JSONDecoder().decode(FingerprintRepository.State.self, from: Data(contentsOf: folder.appending(path: "state.json")))
    }

    func cleanup() { try? FileManager.default.removeItem(at: folder) }
}

struct FingerprintRepositoryTests {
    @Test func coldBaselineIsCheckedAndNeverMasksDamagedActiveSlots() async throws {
        let f = try Fixture(targetCount: 1)
        defer { f.cleanup() }
        let baseline = f.folder.appendingPathExtension("json")
        defer { try? FileManager.default.removeItem(at: baseline) }
        let current = try #require(f.initial.first { $0.key.hasSuffix(".current.json") }?.value)
        try current.write(to: baseline)
        let stalled = FingerprintRepository(directory: f.folder, bootstrap: f.repo.bootstrap, fetch: { _, _ in
            try await Task.sleep(for: .seconds(60))
            return nil
        })
        let cold = try await stalled.select(baseline: baseline, timeout: .milliseconds(50))
        #expect(cold.stale && cold.snapshot?.digest == f.repo.bootstrap.current)
        #expect(try cold.snapshot?.input.readToEnd() == current)
        try Data([0]).write(to: baseline)
        await #expect(throws: (any Error).self) { try await stalled.select(baseline: baseline, timeout: .milliseconds(50)) }
        try current.write(to: baseline)
        try await f.mirror.replace(f.signer.mirror(4, serial: 2))
        try await f.repo.refresh()
        let state = try f.state()
        for slot in [state.current, state.previous] {
            try FileManager.default.removeItem(at: f.folder.appending(path: #require(slot)))
        }
        await f.mirror.replace([:])
        await #expect(throws: (any Error).self) { try await f.repo.select(baseline: baseline) }
    }

    @Test func lostStateDoesNotReinitializeAnActivatedCache() async throws {
        let f = try Fixture(targetCount: 1)
        defer { f.cleanup() }
        try await f.mirror.replace(f.signer.mirror(4, serial: 2))
        try await f.repo.refresh()
        let previous = try #require(try f.state().previous)
        let baseline = f.folder.appending(path: previous)
        try FileManager.default.removeItem(at: f.folder.appending(path: "state.json"))
        await f.mirror.replace([:])
        await #expect(throws: (any Error).self) { try await f.repo.select(baseline: baseline) }
        try FileManager.default.removeItem(at: f.folder.appending(path: "initialized"))
        await #expect(throws: (any Error).self) { try await f.repo.select(baseline: baseline) }
        await f.mirror.replace(f.initial)
        await #expect(throws: (any Error).self) { try await f.repo.refresh() }
    }

    @Test func packagedIndexCanStartOffline() async throws {
        let bundle = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "App/LinuxCLI/fingerprints-r4.json")
        let base = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: base) }
        let repo = FingerprintRepository(directory: base, bootstrap: .production,
                                         fetch: { _, _ in throw URLError(.notConnectedToInternet) })
        let selected = try await repo.select(baseline: bundle)
        let index = try #require(selected.snapshot)
        #expect(selected.stale && index.revision == 4 && index.slot == .current)
        #expect(try index.releases().count == 231)
        #expect(!FileManager.default.fileExists(atPath: base.appending(path: "state.json").path))
    }

    @Test func untrustedRootAndExpiredMetadataCannotActivate() async throws {
        let f = try Fixture(targetCount: 1)
        defer { f.cleanup() }
        let other = try Authority(targetCount: 1)
        try await f.mirror.replace(other.mirror(3, serial: 1))
        let wrong = try await f.repo.select()
        #expect(wrong.snapshot == nil)
        await f.mirror.replace(f.initial)
        var expired = f.repo
        expired.clock = { start.addingTimeInterval(86_400) }
        let stale = try await expired.select()
        #expect(stale.snapshot == nil)
        #expect(try f.state().current == nil)
    }

    @Test func transportChecksLocationStatusAndStreamLimit() async throws {
        let url = URL(string: "https://example.invalid/1.root.json")!
        func read(_ count: Int, status: Int = 200, length: Int? = nil, other: Bool = false) async throws -> Data? {
            let bytes = AsyncStream<UInt8> { continuation in
                for _ in 0..<count { continuation.yield(42) }
                continuation.finish()
            }
            let response = HTTPURLResponse(url: other ? url.appending(path: "other") : url,
                                           statusCode: status, httpVersion: nil,
                                           headerFields: length.map { ["Content-Length": String($0)] })!
            return try await FingerprintTransport.read(bytes, response: response, url: url, limit: 8)
        }
        #expect(try await read(8) == Data(repeating: 42, count: 8))
        #expect(try await read(0, status: 404) == nil)
        await #expect(throws: (any Error).self) { try await read(9) }
        await #expect(throws: (any Error).self) { try await read(1, length: 9) }
        await #expect(throws: (any Error).self) { try await read(1, status: 302) }
        await #expect(throws: (any Error).self) { try await read(1, other: true) }
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["DUO_SIGNED_R4_TEST"] != nil))
    func signedReleaseAcceptance() async throws {
        let path = try #require(ProcessInfo.processInfo.environment["DUO_SIGNED_R4_TEST"])
        let base = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: base) }
        let repo = FingerprintRepository(directory: base, bootstrap: .production, fetch: { name, limit in
            try FingerprintFiles(path).read(name, limit: limit)
        })
        let online = try await repo.select()
        let current = try #require(online.snapshot)
        #expect(!online.stale && current.revision == 4)
        #expect(try current.releases().count == 231)
        let later = Date().addingTimeInterval(86400)
        let offline = FingerprintRepository(directory: base, bootstrap: .production,
                                            fetch: { _, _ in throw URLError(.notConnectedToInternet) },
                                            clock: { later })
        let cached = try await offline.select()
        #expect(cached.stale && cached.snapshot?.digest == current.digest)
        try FileManager.default.removeItem(at: base.appending(path: current.digest))
        let recovered = try await offline.select()
        let previous = try #require(recovered.snapshot)
        #expect(recovered.stale && previous.revision == 3 && previous.slot == .previous)
        #expect(try previous.releases().count == 225)
    }


    #if DUO_FINGERPRINT_PREVIEW
    @Test func localMirrorRequiresSeparateRootAndCache() throws {
        let path = "DUO_FINGERPRINT_MIRROR"
        let root = "DUO_FINGERPRINT_ROOT_SHA256"
        let pin = FingerprintRepository.Bootstrap.preview.root
        #expect(try FingerprintRepository.localMirror([:]) == nil)
        for invalid in [[path: "/mirror"], [root: pin], [path: "/mirror", root: "invalid"],
                        [path: "/mirror", root: pin, "DUO_VERIFIED_INDEX_CACHE": "/cache"]] {
            #expect(throws: (any Error).self) { try FingerprintRepository.localMirror(invalid) }
        }
        let local = try #require(try FingerprintRepository.localMirror([path: "/mirror", root: pin]))
        #expect(local.directory != FingerprintRepository.production.directory)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["DUO_FINGERPRINT_MIRROR"] != nil))
    func signedMirrorAcceptance() async throws {
        let base = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: base) }
        var env = ProcessInfo.processInfo.environment
        let config = try FingerprintRepository.localMirror(env, storage: base)
        let repo = try #require(config)
        let online = try await repo.select()
        let current = try #require(online.snapshot)
        #expect(!online.stale)
        #expect(current.revision == 4 && current.slot == .current)
        #expect(try current.releases().count == 231)
        env["DUO_FINGERPRINT_MIRROR"] = base.appending(path: "unavailable").path
        let disconnected = try FingerprintRepository.localMirror(env, storage: base)
        var offline = try #require(disconnected)
        let future = Date().addingTimeInterval(86400)
        offline.clock = { future }
        let cached = try await offline.select()
        #expect(cached.stale && cached.snapshot?.digest == current.digest)
        try FileManager.default.removeItem(at: repo.directory.appending(path: current.digest))
        let recovered = try await offline.select()
        let previous = try #require(recovered.snapshot)
        #expect(recovered.stale && previous.revision == 3 && previous.slot == .previous)
        #expect(try previous.releases().count == 225)
        try FileManager.default.removeItem(at: repo.directory.appending(path: previous.digest))
        await #expect(throws: (any Error).self) { try await offline.select() }
    }
    #endif

    @Test(arguments: [1, 3])
    func releasePolicyIsBoundToThePinnedRoot(targetCount: Int) async throws {
        let f = try Fixture(targetCount: targetCount)
        defer { f.cleanup() }
        try await f.repo.refresh()
        let other = try Authority(after: f.signer, targetCount: targetCount == 1 ? 3 : 1)
        await f.mirror.replace(try other.mirror(4, serial: 2))
        await #expect(throws: (any Error).self) { try await f.repo.refresh(force: true) }
        #expect(try f.state().root == f.signer.root)
        let rotated = try Authority(after: f.signer, targetCount: targetCount)
        await f.mirror.replace(try rotated.mirror(4, serial: 2))
        try await f.repo.refresh(force: true)
        #expect(try f.state().root == rotated.root)
        #expect(try f.state().revision == 4)
    }

    @Test func concurrentQueriesReuseOneActivationAndSeparateInputs() async throws {
        let f = try Fixture()
        defer { f.cleanup() }
        async let one = f.repo.select()
        async let two = f.repo.select()
        let (first, second) = try await (one, two)
        let snapshot = try #require(first.snapshot)
        #expect(!first.stale && !second.stale)
        #expect(snapshot.input !== second.snapshot?.input)
        #expect(try snapshot.releases().count == 3)
        #expect(try snapshot.input.readToEnd() == second.snapshot?.input.readToEnd())
        #expect(await f.mirror.requests.filter { $0 == "timestamp.json" }.count == 1)
        let previous = try f.state()
        let next = try f.signer.mirror(4, serial: 2)
        await f.mirror.replace(next)
        try await f.repo.refresh(force: true)
        #expect(try f.state().previous == previous.current)
        #expect(try f.state().revision == 4)
    }

    @Test func publicStateCannotProvideTrustedOfflineData() async throws {
        let f = try Fixture()
        defer { f.cleanup() }
        try await f.repo.refresh()
        let state = f.folder.appending(path: "state.json")
        let before = try Data(contentsOf: state)
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: state.path)
        await #expect(throws: (any Error).self) { try await f.repo.select() }
        #expect(try Data(contentsOf: state) == before)
    }

    @Test func extendedGrantsInvalidatePrivateModes() async throws {
        for directory in [false, true] {
            let f = try Fixture()
            defer { f.cleanup() }
            try await f.repo.refresh()
            let target = directory ? f.folder : f.folder.appending(path: "state.json")
            let command = Process()
            command.executableURL = URL(filePath: "/bin/chmod")
            command.arguments = ["+a", directory ? "everyone allow list" : "everyone allow read", target.path]
            try command.run()
            command.waitUntilExit()
            try #require(command.terminationStatus == 0)
            await #expect(throws: (any Error).self) { try await f.repo.select() }
        }
    }

    @Test func existingPublicCacheRemainsUntouched() async throws {
        let f = try Fixture()
        defer { f.cleanup() }
        try FileManager.default.createDirectory(at: f.folder, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o755])
        await #expect(throws: (any Error).self) { try await f.repo.refresh() }
        #expect(await f.mirror.requests.isEmpty)
        #expect(try FileManager.default.contentsOfDirectory(atPath: f.folder.path).isEmpty)
    }

    @Test func coldOfflineAndCorruptSlotsDoNotResetFloor() async throws {
        let f = try Fixture()
        defer { f.cleanup() }
        await f.mirror.replace([:])
        let cold = try await f.repo.select()
        #expect(cold.snapshot == nil && cold.stale)
        await f.mirror.replace(f.initial)
        try await f.repo.refresh()
        let state = try f.state()
        try Data([0]).write(to: f.folder.appending(path: #require(state.current)))
        await f.mirror.replace([:])
        let saved = try await f.repo.select()
        #expect(saved.stale && saved.snapshot?.slot == .previous && saved.snapshot?.revision == 2)
        try FileManager.default.removeItem(at: f.folder.appending(path: #require(state.previous)))
        await #expect(throws: (any Error).self) { try await f.repo.select() }
        #expect(try f.state().revision == 3)
        await f.mirror.replace(f.initial)
        try await f.repo.refresh()
        #expect(try FingerprintPreview.load(f.folder.path, bootstrap: f.repo.bootstrap).slot == .current)
    }

    @Test func interruptedRotationRevokesOldKeysAndRetainsLastCatalog() async throws {
        let f = try Fixture()
        defer { f.cleanup() }
        try await f.repo.refresh()
        let old = try f.state()
        let issuer = try Authority(after: f.signer)
        let fresh = try issuer.mirror(4, serial: 2)
        var interrupted = fresh
        interrupted.removeValue(forKey: fresh.keys.first { $0.hasSuffix(".current.json") }!)
        await f.mirror.replace(interrupted)
        await #expect(throws: (any Error).self) { try await f.repo.refresh(force: true) }
        #expect(try f.state().current == old.current)
        #expect(try f.state().root == issuer.root)
        try await f.mirror.replace(f.signer.mirror(4, serial: 3))
        let fallback = try await f.repo.select()
        #expect(fallback.stale && fallback.snapshot?.revision == 3)
        await f.mirror.replace(fresh)
        try await f.repo.refresh(force: true)
        #expect(try f.state().revision == 4)
    }

    @Test func corruptedReplayMissingQuorumAndRewrittenHistoryFailClosed() async throws {
        for failure in ["missing-quorum", "rotation", "truncated", "expired", "rewrite", "jump", "equivocation", "rollback"] {
            let f = try Fixture()
            defer { f.cleanup() }
            try await f.repo.refresh()
            let before = try f.state()
            var repo = f.repo
            var feed = try f.signer.mirror(4, serial: 2)
            switch failure {
            case "missing-quorum": feed = try f.signer.mirror(4, serial: 2, targetSignatures: 1)
            case "rotation": feed = try Authority(after: f.signer, skipOldQuorum: true).mirror(4, serial: 2)
            case "truncated": feed["2.snapshot.json"]?.removeLast()
            case "expired": repo.clock = { start.addingTimeInterval(86_400) }
            case "rewrite": feed = try f.signer.mirror(4, serial: 2, replacing: true)
            case "jump": feed = try f.signer.mirror(6, serial: 2, replacing: true)
            case "equivocation": feed = try f.signer.mirror(3, serial: 2, replacing: true)
            default: feed = try f.signer.mirror(2, serial: 2)
            }
            await f.mirror.replace(feed)
            await #expect(throws: (any Error).self) { try await repo.refresh(force: true) }
            #expect(try f.state().current == before.current)
            #expect(try f.state().revision == 3)
        }
    }

    @Test func interruptedShorterHistoryIsRejectedEvenIfTheLatestContainsTheBootstrap() async throws {
        let f = try Fixture()
        defer { f.cleanup() }
        try await f.repo.refresh()
        let middle = try f.signer.mirror(4, serial: 2, shortened: true)
        await f.mirror.replace(middle.filter { !$0.key.hasSuffix(".manifest.json") })
        await #expect(throws: (any Error).self) { try await f.repo.refresh(force: true) }
        let latest = try f.signer.mirror(6, serial: 3)
        await f.mirror.replace(latest.merging(middle) { new, _ in new })
        await #expect(throws: (any Error).self) { try await f.repo.refresh(force: true) }
        #expect(try f.state().revision == 3)
    }

    @Test func newerCacheMustAlsoMatchTheNewBuildsBootstrapHistory() async throws {
        for conflict in [false, true] {
            let f = try Fixture()
            defer { f.cleanup() }
            try await f.repo.refresh()
            let next = try f.signer.mirror(5, serial: 2, changeAddition: conflict)
            await f.mirror.replace(next)
            try await f.repo.refresh(force: true)
            let upgraded = try f.signer.mirror(4, serial: 3)
            let pin = Trust.hash(upgraded.first { $0.key.hasSuffix(".manifest.json") }!.value)
            let digest = Trust.hash(upgraded.first { $0.key.hasSuffix(".current.json") }!.value)
            let repo = FingerprintRepository(
                directory: f.folder, bootstrap: .init(root: Trust.hash(f.signer.root), revision: 4, pin: pin, current: digest, count: 4),
                fetch: f.mirror.fetch, clock: { start })
            if conflict {
                await #expect(throws: (any Error).self) { try await repo.select() }
                await #expect(throws: (any Error).self) { try await repo.refresh(force: true) }
                await f.mirror.replace([:])
                await #expect(throws: (any Error).self) { try await repo.select() }
                let last = try f.signer.mirror(6, serial: 4)
                let latestPin = Trust.hash(last.first { $0.key.hasSuffix(".manifest.json") }!.value)
                let latestDigest = Trust.hash(last.first { $0.key.hasSuffix(".current.json") }!.value)
                let latest = FingerprintRepository(
                    directory: f.folder, bootstrap: .init(root: Trust.hash(f.signer.root), revision: 6, pin: latestPin,
                                                         current: latestDigest, count: 6), fetch: f.mirror.fetch, clock: { start })
                await #expect(throws: (any Error).self) { try await latest.select() }
            } else {
                let selected = try await repo.select()
                #expect(selected.snapshot?.revision == 5)
            }
        }
    }

    @Test func conflictingBuildEvidenceRemainsBindingWhenReturningToTheOlderBuild() async throws {
        let f = try Fixture()
        defer { f.cleanup() }
        try await f.repo.refresh()
        try await f.mirror.replace(f.signer.mirror(4, serial: 2, changeAddition: true))
        try await f.repo.refresh(force: true)
        let upgraded = try f.build(f.signer.mirror(4, serial: 3))
        await #expect(throws: (any Error).self) { try await upgraded.select() }
        #expect(try f.state().bootstraps?.contains(upgraded.bootstrap) == true)
        await f.mirror.replace([:])
        await #expect(throws: (any Error).self) { try await f.repo.select() }
        #expect(throws: (any Error).self) {
            try FingerprintPreview.load(f.folder.path, bootstrap: f.repo.bootstrap)
        }
    }

    @Test func offlineEqualSizeBuildRequiresIdenticalEntries() async throws {
        let f = try Fixture()
        defer { f.cleanup() }
        try await f.repo.refresh()
        try await f.mirror.replace(f.signer.mirror(4, serial: 2))
        try await f.repo.refresh(force: true)
        await f.mirror.replace([:])
        let build = try f.build(f.signer.mirror(5, serial: 3, changeAddition: true, currentCount: 4))
        await #expect(throws: (any Error).self) { try await build.select() }
        await #expect(throws: (any Error).self) { try await f.repo.select() }
    }

    @Test func coldFallbackRejectsConflictingBuildsBeforeRootDownload() async throws {
        let f = try Fixture()
        defer { f.cleanup() }
        await f.mirror.replace([:])
        let cold = try await f.repo.select()
        #expect(cold.snapshot == nil && cold.stale)
        let shorter = try f.build(f.signer.mirror(4, serial: 2, currentCount: 2))
        await #expect(throws: (any Error).self) { try await shorter.select() }
        await #expect(throws: (any Error).self) { try await f.repo.select() }
    }

    @Test func coldBuildSurvivesMissingRoot() async throws {
        let f = try Fixture()
        defer { f.cleanup() }
        let newer = try f.build(f.signer.mirror(4, serial: 2))
        await f.mirror.replace([:])
        let cold = try await newer.select()
        #expect(cold.snapshot == nil && cold.stale)
        try await f.mirror.replace(f.signer.mirror(5, serial: 3, changeAddition: true))
        await #expect(throws: (any Error).self) { try await f.repo.refresh() }
        #expect(try f.state().current == nil)
    }

    @Test func interruptedPreviousSlotRemainsBinding() async throws {
        let f = try Fixture()
        defer { f.cleanup() }
        try await f.repo.refresh()
        let middle = try f.signer.mirror(5, serial: 2, shortened: true)
        await f.mirror.replace(middle)
        await #expect(throws: (any Error).self) { try await f.repo.refresh(force: true) }
        let next = try f.signer.mirror(7, serial: 3)
        await f.mirror.replace(next.merging(middle) { latest, _ in latest })
        await #expect(throws: (any Error).self) { try await f.repo.refresh(force: true) }
        #expect(try f.state().revision == 3)
    }

    @Test func olderBuildCanCompleteInterruptedNewerBootstrap() async throws {
        let f = try Fixture()
        defer { f.cleanup() }
        let next = try f.signer.mirror(4, serial: 2)
        let upgraded = try f.build(next)
        await f.mirror.replace(["1.root.json": f.signer.root])
        await #expect(throws: (any Error).self) { try await upgraded.refresh() }
        #expect(try f.state().current == nil)
        await f.mirror.replace(f.initial)
        await #expect(throws: (any Error).self) { try await f.repo.refresh() }
        await f.mirror.replace(next)
        let selected = try await f.repo.select()
        #expect(!selected.stale && selected.snapshot?.revision == 4)
        #expect(await f.mirror.requests.filter { $0 == "1.root.json" }.count == 1)
    }

    @Test func interveningBuildCannotHideRemovalAndRestorationOfAnEntry() async throws {
        let f = try Fixture()
        defer { f.cleanup() }
        try await f.repo.refresh()
        try await f.mirror.replace(f.signer.mirror(4, serial: 2, currentCount: 5))
        try await f.repo.refresh(force: true)
        let upgraded = try f.build(f.signer.mirror(5, serial: 3, currentCount: 4))
        try await f.mirror.replace(f.signer.mirror(7, serial: 4))
        await #expect(throws: (any Error).self) { try await upgraded.refresh() }
        await f.mirror.replace([:])
        await #expect(throws: (any Error).self) { try await upgraded.select() }
        await #expect(throws: (any Error).self) { try await f.repo.select() }
        #expect(try f.state().revision == 4)
    }

    @Test func rejectedCatalogKeepsTheVerifiedTargetsFloorAfterRotation() async throws {
        let f = try Fixture()
        defer { f.cleanup() }
        try await f.repo.refresh()
        try await f.mirror.replace(f.signer.mirror(2, serial: 10))
        await #expect(throws: (any Error).self) { try await f.repo.refresh(force: true) }
        #expect(try f.state().roles["targets"]?.version == 10)
        let next = try Authority(after: f.signer)
        try await f.mirror.replace(next.mirror(4, serial: 3))
        await #expect(throws: (any Error).self) { try await f.repo.refresh(force: true) }
        #expect(try f.state().revision == 3)
        try await f.mirror.replace(next.mirror(4, serial: 11))
        try await f.repo.refresh(force: true)
        #expect(try f.state().revision == 4)
    }

    @Test func absentColdCacheCanUseBundledProbeOnReadOnlyVolume() async throws {
        let f = try Fixture()
        defer { f.cleanup() }
        try FileManager.default.createDirectory(at: f.folder, withIntermediateDirectories: false,
                                               attributes: [.posixPermissions: 0o500])
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: f.folder.path) }
        let repo = FingerprintRepository(directory: f.folder.appending(path: "missing"), bootstrap: f.repo.bootstrap,
                                         fetch: f.mirror.fetch, clock: { start })
        let selected = try await repo.select()
        #expect(selected.snapshot == nil && selected.stale)
        #expect(await f.mirror.requests.isEmpty)
    }

    @Test func higherBundledFloorKeepsLocalTrustAndRefreshesAnOlderCache() async throws {
        for activated in [true, false] {
            let f = try Fixture()
            defer { f.cleanup() }
            if !activated { await f.mirror.replace(["1.root.json": f.signer.root]) }
            let first = try await f.repo.select()
            #expect((first.snapshot != nil) == activated)
            let upgraded = try f.signer.mirror(4, serial: 2)
            let pin = Trust.hash(upgraded.first { $0.key.hasSuffix(".manifest.json") }!.value)
            let digest = Trust.hash(upgraded.first { $0.key.hasSuffix(".current.json") }!.value)
            let repo = FingerprintRepository(
                directory: f.folder, bootstrap: .init(root: Trust.hash(f.signer.root), revision: 4, pin: pin, current: digest, count: 4),
                fetch: f.mirror.fetch, clock: { start })
            await f.mirror.replace(f.initial)
            let offline = try await repo.select()
            #expect(offline.stale)
            #expect(offline.snapshot?.revision == (activated ? 3 : nil))
            await f.mirror.replace(upgraded.merging(f.initial) { latest, _ in latest })
            let refreshed = try await repo.select()
            #expect(!refreshed.stale && refreshed.snapshot?.revision == 4)
            #expect(await f.mirror.requests.filter { $0 == "1.root.json" }.count == 1)
        }
    }

    @Test func cancellingAWaitingReaderDoesNotReturnStaleDataOrMutateState() async throws {
        let f = try Fixture()
        defer { f.cleanup() }
        try await f.repo.refresh()
        let held = try FingerprintFiles(f.folder.path)
        defer { withExtendedLifetime(held) {} }
        #expect(try held.tryLock())
        let task = Task { try await f.repo.select() }
        try await Task.sleep(for: .milliseconds(25))
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(try f.state().revision == 3)
        #expect(await f.mirror.requests.filter { $0 == "timestamp.json" }.count == 1)
    }

    @Test func canonicalKeysUsePublisherOrder() throws {
        let data = try Trust.canonical(["2b": 2, "10a": 1, "_type": 3, "abc": 4])
        #expect(String(decoding: data, as: UTF8.self) == #"{"10a":1,"2b":2,"_type":3,"abc":4}"#)
    }

    @Test func authenticatedManifestRemainsPinnedAcrossNetworkInterruption() async throws {
        let f = try Fixture()
        defer { f.cleanup() }
        try await f.repo.refresh()
        var incomplete = try f.signer.mirror(4, serial: 2)
        incomplete.removeValue(forKey: incomplete.keys.first { $0.hasSuffix(".manifest.json") }!)
        await f.mirror.replace(incomplete)
        await #expect(throws: (any Error).self) { try await f.repo.refresh(force: true) }
        try await f.mirror.replace(f.signer.mirror(4, serial: 3, changeAddition: true))
        await #expect(throws: (any Error).self) { try await f.repo.refresh(force: true) }
        #expect(try f.state().revision == 3)
        try await f.mirror.replace(f.signer.mirror(4, serial: 4))
        try await f.repo.refresh(force: true)
        #expect(try f.state().revision == 4)
    }

    @Test func damagedCommitmentPreventsSkippingAnInterruptedRevision() async throws {
        let f = try Fixture()
        defer { f.cleanup() }
        try await f.repo.refresh()
        let middle = try f.signer.mirror(4, serial: 2)
        let later = try f.signer.mirror(5, serial: 3)
        for feed in [middle, later] {
            await f.mirror.replace(feed.filter { !$0.key.hasSuffix(".manifest.json") })
            await #expect(throws: (any Error).self) { try await f.repo.refresh(force: true) }
        }
        let parent = try #require(f.state().pending?.parent)
        let file = f.folder.appending(path: parent)
        let record = try Data(contentsOf: file)
        try Data([0]).write(to: file)
        await f.mirror.replace(later.merging(middle) { latest, _ in latest })
        await #expect(throws: (any Error).self) { try await f.repo.refresh(force: true) }
        #expect(try f.state().revision == 3)
        try record.write(to: file)
        try await f.repo.refresh(force: true)
        #expect(try f.state().revision == 5)
    }

    @Test func jumpingPastInterruptedRevisionRequiresItsOriginalHistory() async throws {
        for conflict in [true, false] {
            let f = try Fixture()
            defer { f.cleanup() }
            try await f.repo.refresh()
            let middle = try f.signer.mirror(4, serial: 2)
            await f.mirror.replace(middle.filter { !$0.key.hasSuffix(".manifest.json") })
            await #expect(throws: (any Error).self) { try await f.repo.refresh(force: true) }
            let next = try f.signer.mirror(5, serial: 3, changeAddition: conflict)
            await f.mirror.replace(next.merging(middle) { latest, _ in latest })
            if conflict {
                await #expect(throws: (any Error).self) { try await f.repo.refresh(force: true) }
                #expect(try f.state().revision == 3)
            } else {
                try await f.repo.refresh(force: true)
                #expect(try f.state().revision == 5)
                #expect(try f.state().pending == nil)
            }
        }
    }

    @Test func snapshotRotationKeepsUnchangedTimestampFloorButAllowsSnapshotRecovery() async throws {
        let f = try Fixture()
        defer { f.cleanup() }
        try await f.repo.refresh()
        var interrupted = try f.signer.mirror(4, serial: 10)
        interrupted.removeValue(forKey: "10.snapshot.json")
        await f.mirror.replace(interrupted)
        await #expect(throws: (any Error).self) { try await f.repo.refresh(force: true) }
        let issuer = try Authority(after: f.signer, rotateOnly: "snapshot")
        try await f.mirror.replace(issuer.mirror(4, serial: 2))
        await #expect(throws: (any Error).self) { try await f.repo.refresh(force: true) }
        #expect(try f.state().revision == 3)
        await f.mirror.replace(interrupted)
        await #expect(throws: (any Error).self) { try await f.repo.refresh(force: true) }
        #expect(try f.state().roles["timestamp"]?.child == nil)
        try await f.mirror.replace(issuer.mirror(4, serial: 2, timestamp: 11))
        try await f.repo.refresh(force: true)
        #expect(try f.state().revision == 4)
    }

    @Test func snapshotRotationReleasesOnlyUnverifiedTargetsAnnouncement() async throws {
        let f = try Fixture(targetCount: 1)
        defer { f.cleanup() }
        try await f.repo.refresh()
        var incomplete = try f.signer.mirror(4, serial: 10)
        incomplete.removeValue(forKey: "10.targets.json")
        await f.mirror.replace(incomplete)
        await #expect(throws: (any Error).self) { try await f.repo.refresh(force: true) }
        let issuer = try Authority(after: f.signer, rotateOnly: "snapshot", targetCount: 1)
        try await f.mirror.replace(issuer.mirror(4, serial: 2, timestamp: 11))
        try await f.repo.refresh(force: true)
        #expect(try f.state().revision == 4)
    }

    @Test func timestampOnlyRotationRetainsPendingTargetsFloor() async throws {
        let f = try Fixture()
        defer { f.cleanup() }
        try await f.repo.refresh()
        var incomplete = try f.signer.mirror(4, serial: 10)
        incomplete.removeValue(forKey: "10.targets.json")
        await f.mirror.replace(incomplete)
        await #expect(throws: (any Error).self) { try await f.repo.refresh(force: true) }
        let issuer = try Authority(after: f.signer, rotateOnly: "timestamp")
        try await f.mirror.replace(issuer.mirror(4, serial: 9))
        await #expect(throws: (any Error).self) { try await f.repo.refresh(force: true) }
        #expect(try f.state().revision == 3)
        try await f.mirror.replace(issuer.mirror(4, serial: 11))
        try await f.repo.refresh(force: true)
        #expect(try f.state().revision == 4)
    }

    @Test func interruptedParentCannotAnnounceAnOlderChild() async throws {
        let f = try Fixture()
        defer { f.cleanup() }
        try await f.repo.refresh()
        var incomplete = try f.signer.mirror(4, serial: 5)
        incomplete.removeValue(forKey: "5.snapshot.json")
        await f.mirror.replace(incomplete)
        await #expect(throws: (any Error).self) { try await f.repo.refresh(force: true) }
        #expect(try f.state().roles["timestamp"]?.child == 5)
        try await f.mirror.replace(f.signer.mirror(4, serial: 4, timestamp: 6))
        await #expect(throws: (any Error).self) { try await f.repo.refresh(force: true) }
        #expect(try f.state().roles["timestamp"]?.version == 6)
        let issuer = try Authority(after: f.signer, rotateOnly: "timestamp")
        try await f.mirror.replace(issuer.mirror(4, serial: 4))
        await #expect(throws: (any Error).self) { try await f.repo.refresh(force: true) }
        #expect(try f.state().revision == 3)
    }
}
