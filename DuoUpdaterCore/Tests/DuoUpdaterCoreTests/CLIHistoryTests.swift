import Foundation
import Testing
@testable import DuoUpdaterCore

@Suite struct CLIHistoryTests {
    private let epoch = Date(timeIntervalSince1970: 1_750_000_000)
    private let root = CLIIdentityToken.random()
    private let object = CLIIdentityToken.random()
    private let entry = CLIIdentityToken.random()
    private let directory = DuoStateDirectory.testProcessScratchRoot.appending(path: UUID().uuidString)
    private let device = UUID()
    private var target: CLIHistoryTarget { .remote(device) }
    private var store: LocalIdentityStore { LocalIdentityStore(directory: directory) }
    private let peer = LinuxSSHIdentity(hostKey: "fixture-a", account: "demo-account")

    private func date(_ hours: Double) -> Date { epoch.addingTimeInterval(hours * 3600) }
    private func context(_ hours: Double = 0, peer: LinuxSSHIdentity? = nil) async throws -> CLIHistoryContext {
        try await store.prepare(store.begin(target, now: date(hours)), scope: .linux(peer ?? self.peer))
    }

    private func hit(_ name: String? = nil, version: String = "1") -> CLIObservationBatch {
        var batch = CLIObservationBatch(root: root, complete: true)
        batch.entities[object] = .init(entries: [name ?? entry: .regular], identity: .signature(.fx, version: version))
        return batch
    }

    private func absent(complete: Bool = true) -> CLIObservationBatch {
        var batch = CLIObservationBatch(root: root, complete: complete)
        batch.missing = [object]
        batch.checkedEntries = [entry]
        return batch
    }

    private func observe(_ batch: CLIObservationBatch, at hours: Double) async throws -> CLIHistory {
        try await store.commit(context(hours), batch: batch, now: date(hours))
        return await store.history(for: target)
    }

    @Test func missingNeedsAnotherReliableRoundAfter72Hours() async throws {
        let initial = try await observe(hit(), at: 0)
        let id = try #require(initial.items.first?.id)
        var incomplete = absent()
        incomplete.checkedEntries = []
        let unchecked = try await observe(incomplete, at: 0.5)
        #expect(unchecked.items.first?.missingSince == nil)
        let start = try await observe(absent(), at: 1)
        #expect(start.items.first?.missingSince == date(1))
        #expect(start.items.first?.confirmed == false)
        let early = try await observe(absent(), at: 72.999)
        #expect(early.items.first?.life == .missing)
        let partial = try await observe(absent(complete: false), at: 73)
        #expect(partial.items.first?.life == .missing && partial.lastScan == .partial)
        let delayed = try await context(74)
        await store.finish(delayed.ticket)
        let offline = await store.history(for: target)
        #expect(offline.lastScan == .failed && offline.lastSuccess == date(73))
        let old = try await context(80)
        await store.finish(old.ticket, legacy: true)
        let legacy = await store.history(for: target)
        #expect(legacy.items.first?.life == .missing && legacy.lastScan == .legacy)
        let archived = try await observe(absent(), at: 81)
        #expect(archived.items.first?.id == id && archived.items.first?.archivedAt == date(81))
        let again = try await observe(absent(), at: 82)
        #expect(again.items.count == 1 && again.items.first?.archivedAt == date(81))
        let reinstalled = try await observe(hit(), at: 83)
        #expect(reinstalled.items.count == 2 && reinstalled.items.first?.id != id)
        let second = try await observe(absent(), at: 84)
        #expect(second.items.first?.missingSince == date(84))
        let boundary = try await observe(absent(), at: 156)
        #expect(boundary.items.filter { $0.life == .archived }.count == 2)
        let pruned = try await observe(absent(), at: 81 + 90 * 24)
        #expect(pruned.items.count == 1 && pruned.items.first?.archivedAt == date(156))
    }

    @Test func returningBeforeArchiveEndsEventAndAllocatesNewInstance() async throws {
        let installed = try await observe(hit(), at: 0)
        _ = try await observe(absent(), at: 1)
        var denied = hit()
        denied.complete = false
        denied.entities[object]?.unavailable = true
        let partial = try await observe(denied, at: 2)
        #expect(partial.items.count == 1 && partial.items.first?.life == .missing)
        let back = try await observe(hit(), at: 90)
        #expect(back.items.count == 2 && back.items.last?.life == .ended)
        #expect(back.items.first?.id != installed.items.first?.id && back.items.first?.missingSince == nil)
        #expect(back.items.first?.change == .rediscovered && back.items.first?.confirmed == true)
        let lost = try await observe(absent(), at: 91)
        #expect(lost.items.first?.missingSince == date(91))
        let silent = try await observe(absent(complete: false), at: 91 + 180 * 24)
        #expect(silent.items.isEmpty)
    }

    @Test func objectEntryAndProductTransitions() async throws {
        let first = try await observe(hit(), at: 0)
        let id = try #require(first.items.first?.id)
        let next = CLIIdentityToken.random()
        let renamed = try await observe(hit(next), at: 1)
        #expect(renamed.items.first?.change == .renamed && renamed.items.first?.id == id)
        let launcher = CLIIdentityToken.random()
        var links = hit(next)
        links.entities[object]?.entries[entry] = .hardLink
        links.entities[object]?.entries[launcher] = .symlink
        let linked = try await observe(links, at: 2)
        let current = try #require(linked.items.first)
        #expect(current.id == id && current.change == .links && current.hardLinks == 1 && current.launchers == 1)
        let copy = CLIIdentityToken.random()
        let copyEntry = CLIIdentityToken.random()
        links.entities[copy] = .init(entries: [copyEntry: .regular], identity: .signature(.fx, version: "1"))
        let duplicate = try await observe(links, at: 3)
        #expect(duplicate.items.count == 2 && Set(duplicate.items.map(\.id)).count == 2)
        let replacement = CLIIdentityToken.random()
        links.entities[object]?.entries[entry] = nil
        links.entities[replacement] = .init(entries: [entry: .regular], identity: .signature(.fx, version: "2"))
        let swapped = try await observe(links, at: 4)
        #expect(swapped.items.first { $0.id == id }?.entries == 2)
        #expect(swapped.items.first { $0.version == "2" }?.change == .replaced)
        links.entities[replacement]?.identity = nil
        let edited = try await observe(links, at: 5)
        #expect(edited.items.first { $0.change == .content }?.confirmed == false)
        links.entities[replacement]?.identity = .signature(.ob, version: nil)
        let claimed = try await observe(links, at: 6)
        #expect(claimed.items.first { $0.product == .ob }?.change == .otherProduct)
        #expect(claimed.items.filter { $0.life == .ended }.count == 1)
    }

    @Test func orderedTicketsAcrossClientsCancellationAndReset() async throws {
        let original = try await observe(hit(), at: 0)
        let old = try await context(1)
        let fresh = try await context(2)
        #expect(old.request.objects == [object] && old.request.entries == [entry])
        #expect(old.request.priorRoot == root && old.request.scopeSalt == fresh.request.scopeSalt)
        try await store.commit(fresh, batch: hit(version: "2"), now: date(2))
        for stale in [old, fresh] {
            await #expect(throws: LocalIdentityStore.Failure.stale) {
                try await store.commit(stale, batch: absent(), now: date(3))
            }
            await store.finish(stale.ticket)
        }
        let observed = await store.history(for: target)
        #expect(observed.items.first?.version == "2" && observed.items.first?.id == original.items.first?.id)
        let cancelled = try await context(4)
        let client = store
        let batch = absent()
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            do {
                _ = try await client.commit(cancelled, batch: batch)
                Issue.record("A cancelled scan committed")
            } catch is CancellationError {} catch { Issue.record(error) }
            await client.finish(cancelled.ticket)
        }
        await task.value
        let failed = await store.history(for: target)
        #expect(failed.lastScan == .failed && failed.items.first?.confirmed == false)
        #expect(failed.items.first?.life == .observed && failed.lastSuccess == date(2))
        let pending = try await context(5)
        try await store.reset(target)
        await #expect(throws: LocalIdentityStore.Failure.stale) {
            try await store.commit(pending, batch: absent())
        }
        let empty = await store.history(for: target)
        #expect(empty.items.isEmpty && empty.pausedCount == 0 && empty.lastSuccess == nil)
        let reset = try await context(6)
        #expect(reset.request.scopeSalt != pending.request.scopeSalt && reset.request.objects.isEmpty)
    }

    @Test func freshnessUsesRequestIdentityAndOfflineRetentionIsIndependent() async throws {
        let first = try await observe(hit(), at: 0)
        let partial = try await observe(absent(complete: false), at: 0)
        #expect(first.lastSuccess == partial.lastSuccess && first.items.first?.confirmed == true)
        #expect(partial.items.first?.confirmed == false && partial.items.first?.missingSince == nil)
        let before = try await store.begin(target, now: date(180 * 24 - 1))
        await store.finish(before)
        let retained = await store.history(for: target)
        #expect(retained.items.first?.life == .observed)
        let after = try await store.begin(target, now: date(180 * 24))
        await store.finish(after)
        let expired = await store.history(for: target)
        #expect(expired.items.isEmpty && expired.lastScan == .failed)
    }

    @Test func concurrentReservationsHaveOneCommitPoint() async throws {
        let first = try await observe(hit(), at: 0)
        let client = store
        let target = self.target
        let now = date(1)
        let tickets = try await withThrowingTaskGroup(of: CLIHistoryTicket.self) { group in
            for _ in 0..<24 {
                group.addTask { try await client.begin(target, now: now) }
            }
            var result: [CLIHistoryTicket] = []
            for try await ticket in group { result.append(ticket) }
            return result
        }
        #expect(Set(tickets.map(\.scanID)).count == 24)
        var ready: [CLIHistoryContext] = []
        for ticket in tickets {
            do { ready.append(try await store.prepare(ticket, scope: .linux(peer))) }
            catch LocalIdentityStore.Failure.stale {}
        }
        #expect(ready.count == 1)
        let winner = try #require(ready.first)
        try await client.commit(winner, batch: hit(version: "2"), now: now)
        let last = await store.history(for: target)
        #expect(last.items.first?.id == first.items.first?.id && last.items.first?.version == "2")
    }

    @Test func scopeRotationMigrationAndIsolation() async throws {
        let initial = try await observe(hit(), at: 0)
        let current = try await context(1)
        let second = try await store.prepare(store.begin(.remote(UUID()), now: date(1)), scope: .linux(peer))
        #expect(second.request.scopeSalt != current.request.scopeSalt && second.request.objects.isEmpty)
        let rotated = LinuxSSHIdentity(hostKey: "fixture-b", account: peer.account)
        let other = LinuxSSHIdentity(hostKey: rotated.hostKey, account: "other-user")
        let scoped = try await context(2, peer: rotated)
        #expect(scoped.request.objects.isEmpty && scoped.request.scopeSalt != current.request.scopeSalt)
        try await store.commit(scoped, batch: hit(version: "2"), now: date(2))
        let paused = await store.history(for: target)
        #expect(paused.items.first?.id != initial.items.first?.id && paused.pausedCount == 1)
        let grant = try #require(paused.migration)
        await #expect(throws: LocalIdentityStore.Failure.stale) {
            try await store.migrate(device: device, generation: grant, peer: other)
        }
        try await store.migrate(device: device, generation: grant, peer: rotated)
        let migrated = await store.history(for: target)
        #expect(migrated.items.first?.id == initial.items.first?.id && migrated.items.first?.confirmed == false)
        #expect(migrated.pausedCount == 1 && migrated.migration == nil)
        let restored = try await context(3, peer: rotated)
        #expect(restored.request.scopeSalt == current.request.scopeSalt)
        let account = try await context(4, peer: other)
        await store.finish(account.ticket, legacy: true)
        let hidden = await store.history(for: target)
        #expect(hidden.migration == nil && hidden.items.isEmpty && hidden.pausedCount == 2)
    }

    @Test func aDamagedRotationCursorLeavesTheDocumentUnchanged() async throws {
        var batch = hit()
        batch.entities[CLIIdentityToken.random()] = .init(
            entries: [CLIIdentityToken.random(): .regular], identity: .signature(.fx, version: "2"))
        let original = try await observe(batch, at: 0)
        #expect(original.items.count == 2)
        let url = directory.appending(path: device.uuidString + ".json")
        var document = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        var generation = try #require(document["current"] as? [String: Any])
        generation["cursor"] = -1
        document["current"] = generation
        let damaged = try JSONSerialization.data(withJSONObject: document)
        try damaged.write(to: url)
        let history = await store.history(for: target)
        #expect(history.readOnly)
        await #expect(throws: (any Error).self) { _ = try await store.begin(target, now: date(1)) }
        #expect(try Data(contentsOf: url) == damaged)
    }

    @Test func rootReplacementAndCorruptOrFutureDocuments() async throws {
        _ = try await observe(hit(), at: 0)
        var replaced = absent()
        replaced.root = CLIIdentityToken.random()
        let rotated = try await observe(replaced, at: 1)
        #expect(rotated.pausedCount == 1 && rotated.items.isEmpty && rotated.lastScan == .partial)
        let url = directory.appending(path: device.uuidString + ".json")
        let data = try Data(contentsOf: url)
        let text = String(decoding: data, as: UTF8.self)
        #expect(!text.contains(peer.account) && !text.contains(peer.hostKey))
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        #expect(attributes[.posixPermissions] as? Int == 0o600)
        for corrupt in [Data("{".utf8), Data(#"{"version":2,"suspended":[]}"#.utf8)] {
            try corrupt.write(to: url)
            let read = await store.history(for: target)
            #expect(read.readOnly)
            await #expect(throws: (any Error).self) { try await store.reset(target) }
            #expect(try Data(contentsOf: url) == corrupt)
        }
    }
}
