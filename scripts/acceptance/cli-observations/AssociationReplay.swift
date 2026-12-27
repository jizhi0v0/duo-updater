import Darwin
import Foundation
import os

/// Exercise the production client, response decoder and shared saved-host
/// store. Only the SSH child is replaced. Inspect each request at that boundary.
@MainActor
enum AssociationReplay {
    private enum Failure: Error { case unexpected(Int) }
    private static func require(_ value: Bool, _ line: Int = #line) throws {
        guard value else { throw Failure.unexpected(line) }
    }

    private struct Request: Decodable {
        struct Binding: Decodable {
            struct Question: Decodable { let token: String, salt: String }
            let selection: Question?
            let objects: [Question]
        }
        let scopeSalt: String
        let objects: [String]
        let entries: [String]
        let bindings: Binding?
    }

    static func verify(_ manifest: LinuxCLIManifest) async throws {
        // The acceptance app runs these scenarios serially. Inspect both
        // diagnostic streams before printing a case result on the real stdout.
        guard let file = tmpfile() else { throw Failure.unexpected(#line) }
        defer { fclose(file) }
        let out = dup(STDOUT_FILENO)
        guard out >= 0 else { throw Failure.unexpected(#line) }
        defer { close(out) }
        let err = dup(STDERR_FILENO)
        guard err >= 0 else { throw Failure.unexpected(#line) }
        defer { close(err) }
        do {
            defer { fflush(nil); dup2(out, STDOUT_FILENO); dup2(err, STDERR_FILENO) }
            try require(fflush(nil) == 0 && dup2(fileno(file), STDOUT_FILENO) >= 0 && dup2(fileno(file), STDERR_FILENO) >= 0)
            print("association-output-check")
            try FileHandle.standardError.write(contentsOf: Data("association-diagnostic-check\n".utf8))
            try await exercise(manifest)
        }
        let log = FileHandle(fileDescriptor: fileno(file), closeOnDealloc: false)
        try log.seek(toOffset: 0)
        let text = String(decoding: try log.readToEnd() ?? Data(), as: UTF8.self)
        try require(text.contains("association-output-check") && text.contains("association-diagnostic-check"))
        try require(!text.contains("private-command") && text.firstMatch(of: /[a-fA-F0-9]{64}/) == nil)
        print("CASE refuse-selection-before-sending")
        print("CASE unreadable-remote-reselection")
        print("CASE association-challenges-stay-scoped")
        print("CASE verified-match-retires-association")
        print("CASE deferred-association-rechecks")
        print("CASE private-association-diagnostics")
    }

    private static func exercise(_ manifest: LinuxCLIManifest) async throws {
        let store = LocalIdentityStore.shared
        let client = try RemoteLinuxClient(destination: .init(host: "example.invalid"))
        func verified(_ key: String) throws -> RemoteLinuxClient.Security {
            try .init(diagnostic: "debug1: Server host key: fixture SHA256:\(key)\ndebug1: Authenticating to fixture as 'test'\n")
        }
        let first = try verified("first"), second = try verified("second")
        let one = UUID(), two = UUID()
        func send(_ state: HistoryReplay.State, operation: @MainActor () async throws -> Void) async throws -> Request? {
            let traffic = OSAllocatedUnfairLock(initialState: HistoryReplay.Traffic())
            try await HistoryReplay.$traffic.withValue(traffic) {
                try await HistoryReplay.withHost(state, manifest: manifest, refresh: operation)
            }
            let sent = traffic.withLock { $0 }
            try require(sent.inputs == sent.requests.count && sent.inputs <= 1)
            guard let diagnostic = sent.diagnostics, let path = sent.connectionLog else { throw Failure.unexpected(#line) }
            let log = String(decoding: diagnostic, as: UTF8.self)
            try require(log.contains("Server host key:") && !FileManager.default.fileExists(atPath: path.path))
            try require(!log.contains("private-command") && log.firstMatch(of: /[a-fA-F0-9]{64}/) == nil)
            guard let bytes = sent.requests.first else { return nil }
            try require(!String(decoding: bytes, as: UTF8.self).contains("private-command"))
            return try JSONDecoder().decode(Request.self, from: bytes)
        }
        func scan(_ id: UUID, _ state: HistoryReplay.State) async throws -> Request {
            let replies = OSAllocatedUnfairLock(initialState: [Bool]())
            let request = try await send(state) {
                try await client.queryManaged([.list], manifest: manifest, approval: nil, includeFingerprints: true,
                                              identityDeviceID: id, verified: { _, _, _ in }, receive: { source, _, result in
                    let snapshot = try? result.get()
                    replies.withLock { $0.append(source == "fingerprints" && snapshot?.schema == 4 && snapshot?.wireOutput == nil) }
                })
            }
            guard let request, replies.withLock({ $0 }) == [true] else { throw Failure.unexpected(#line) }
            return request
        }
        func choose(_ id: UUID, _ state: HistoryReplay.State, _ peer: RemoteLinuxClient.Security,
                    refusal: CLIAssociationError? = nil) async throws -> Request? {
            try await send(state) {
                do {
                    try await client.associate("private-command", with: .codex, device: id, manifest: manifest, verified: peer)
                    try require(refusal == nil)
                } catch let error as CLIAssociationError {
                    try require(error == refusal)
                }
            }
        }
        func bound(_ id: UUID) async throws -> Request.Binding.Question {
            let selection = try await choose(id, .choose, first)
            let query = try await scan(id, .bound)
            guard let choice = selection?.bindings?.selection, let challenge = query.bindings?.objects.first
            else { throw Failure.unexpected(#line) }
            try require(choice.salt == challenge.salt && choice.token != challenge.token)
            let history = await store.history(for: .remote(id))
            try require(history.associationCount == 1 && history.items.contains {
                $0.association == .codex && !$0.associationPaused && !$0.confirmed && $0.version == nil
            })
            return challenge
        }
        let initial = try await scan(one, .found)
        let known = await store.history(for: .remote(one))
        try require(known.items.count == 1 && known.items.first?.confirmed == true)
        try require(try await choose(one, .choose, second, refusal: .changed) == nil)
        try require(try await choose(one, .observationsOnly, first, refusal: .unsupported) == nil)
        let denied = await store.history(for: .remote(one))
        try require(denied.associationCount == 0 && denied.lastScan == .complete && denied.lastSuccess == known.lastSuccess)
        try require(denied.items.first?.id == known.items.first?.id && denied.items.first?.confirmed == true)

        let old = try await bound(one)
        let unavailable = try await choose(one, .unreadableChoice, first, refusal: .unavailable)
        try require(unavailable?.bindings?.selection != nil)
        try require(await store.history(for: .remote(one)).items.contains { $0.association == .codex && $0.associationPaused })
        let restored = try await scan(one, .restored)
        try require(restored.bindings == nil && restored.objects.contains(old.token))
        try require(await store.history(for: .remote(one)).items.contains { $0.association == .codex && $0.associationPaused })

        let current = try await bound(one)
        try require(current.token == old.token && current.salt != old.salt)
        let independent = try await scan(two, .found)
        let rotated = try await scan(one, .anotherKey)
        guard let migration = await store.history(for: .remote(one)).migration else { throw Failure.unexpected(#line) }
        try await store.migrate(device: one, generation: migration, verified: second)
        let migrated = try await scan(one, .migrated)
        try require(migrated.bindings?.objects.first?.salt == current.salt && migrated.scopeSalt == initial.scopeSalt)
        let login = try await scan(one, .anotherAccount)
        for request in [independent, rotated, login] {
            try require(request.scopeSalt != initial.scopeSalt && request.entries.isEmpty && request.objects.isEmpty)
            try require(request.bindings == nil)
        }
        try require(await store.history(for: .remote(one)).migration == nil)
        let separate = try await bound(two)
        try require(separate.salt != current.salt && separate.token != current.token)
        try await store.removeAllAssociations(.remote(one))
        try require(await store.history(for: .remote(one)).associationCount == 0)
        try require(try await scan(two, .bound).bindings?.objects.first?.salt == separate.salt)

        let edited = CLIHistoryTarget.remote(two, route: UUID())
        guard let check = await store.beginVerification(device: two, route: edited.route) else { throw Failure.unexpected(#line) }
        try await store.verified(first, check: check)
        do {
            try await store.removeAllAssociations(.remote(two))
            throw Failure.unexpected(#line)
        } catch LocalIdentityStore.Failure.stale {}
        try require(await store.history(for: edited).associationCount == 1)
        guard let original = await store.beginVerification(device: two) else { throw Failure.unexpected(#line) }
        try await store.verified(first, check: original)
        let promoted = try await scan(two, .promoted)
        try require(promoted.bindings?.objects.first?.salt == separate.salt)
        let fresh = await store.history(for: .remote(two))
        try require(fresh.associationCount == 0 && fresh.items.filter { $0.confirmed && $0.product == .graff }.count == 2)
        try require(try await scan(two, .promoted).bindings == nil)
        let three = UUID()
        let prior = try await scan(three, .found)
        let owner = try await bound(three)
        let target = CLIHistoryTarget.remote(three)
        guard let chosen = await store.history(for: target).items.first(where: { $0.association == .codex })
        else { throw Failure.unexpected(#line) }
        // Seed earlier history spanning two pages. Both rechecks go through
        // the managed client, including the actual pagination and decoder.
        let older = String(repeating: "0", count: 64)
        let intent = CLIAssociation(product: .ob, salt: CLIIdentityToken.random(), proof: CLIIdentityToken.random())
        func save(_ entries: [String: LinuxObservation.LinkKind]) async throws {
            let context = try await store.prepare(store.begin(target, purpose: .selection), scope: .linux(first.peer))
            guard let root = context.request.priorRoot else { throw Failure.unexpected(#line) }
            try await store.associate(context, root: root, object: older,
                                      evidence: .init(entries: entries, proof: intent.proof), intent: intent)
        }
        let shared = LinuxObservationRequest(scopeSalt: prior.scopeSalt).entryToken("private-command")
        var oldNames: [String: LinuxObservation.LinkKind] = [shared: .regular]
        for i in 1..<4096 { oldNames[CLIIdentityToken.digest("former-\(i)")] = .hardLink }
        try await save(oldNames)
        try await save([CLIIdentityToken.digest("one-more"): .regular])
        let page = try await scan(three, .deferredChoice)
        try require(page.objects == [older] && Set(page.entries) == Set(oldNames.keys))
        try require(page.bindings?.objects.count == 1 && page.bindings?.objects.first?.token == older)
        let interim = await store.history(for: target)
        try require(interim.items.contains { $0.id == chosen.id && !$0.associationPaused && $0.lastSeen == chosen.lastSeen })
        try require(interim.items.contains { $0.associationID == intent.id && $0.associationPaused && $0.missingSince == nil })
        let next = try await scan(three, .bound)
        try require(next.bindings?.objects.first?.token == owner.token && next.bindings?.objects.first?.salt == owner.salt)
        try require(await store.history(for: target).items.contains { $0.id == chosen.id && !$0.associationPaused })
        for device in [one, two, three] { try await store.reset(.remote(device)) }
    }
}
