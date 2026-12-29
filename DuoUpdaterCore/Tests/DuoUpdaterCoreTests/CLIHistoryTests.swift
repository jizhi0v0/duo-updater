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
        #expect(offline.lastScan == .failed && offline.lastSuccess == early.lastSuccess)
        let old = try await context(80)
        try await store.finishLegacy(old.ticket)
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

    @Test func unmatchedRemoteCopyAfterRevocationHasNoProofOfAnEdit() async throws {
        let release = CLICatalogTests()
        let store = LocalIdentityStore(directory: directory, catalog: release.cache)
        let artifact = release.records[1]
        try release.cache.install(release.signed(5))
        var batch = hit()
        batch.entities[object]?.identity = .exact(artifact)
        try await store.commit(context(0), batch: batch, now: date(0))
        let old = try #require(await store.history(for: target).items.first)
        #expect(old.confirmed && old.version == artifact.version)
        try release.cache.install(release.signed(6, release.records.filter { $0 != artifact }, revoked: [artifact.sha256]))
        batch.entities[object]?.identity = nil
        for hour in [1.0, 2.0] {
            try await store.commit(context(hour), batch: batch, now: date(hour))
            let current = try #require(await store.history(for: target).items.first)
            #expect(current.id == old.id && !current.confirmed && current.version == nil)
            #expect(current.issue == .untrusted && current.change != .content && current.life == .observed)
        }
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

    @Test func movingAKnownCopyOverAnOccupiedEntryRecordsReplacement() async throws {
        for product in [CLIProduct.fx, .ob] {
            try await store.reset(target)
            let copy = CLIIdentityToken.random()
            let second = CLIIdentityToken.random()
            var both = hit()
            both.entities[copy] = .init(entries: [second: .regular], identity: .signature(product, version: "2"))
            let separate = try await observe(both, at: 0)
            let id = try #require(separate.items.first { $0.version == "2" }?.id)
            var replaced = absent()
            replaced.entities[copy] = .init(entries: [entry: .regular], identity: .signature(product, version: "2"))
            var partial = replaced
            partial.missing = []
            partial.complete = false
            let during = try await observe(partial, at: 0.5)
            #expect(during.items.first { $0.id == id }?.change == (product == .fx ? .replaced : .otherProduct))
            #expect(during.items.allSatisfy { $0.missingSince == nil })
            let after = try await observe(replaced, at: 1)
            let winner = try #require(after.items.first { $0.id == id })
            #expect(winner.change == (product == .fx ? .replaced : .otherProduct))
            #expect(winner.confirmed && after.items.first { $0.id != id }?.life == .missing)
        }
    }

    @Test func partialCoverageReportsOnlySeenLinksButStillChecksOldEntries() async throws {
        let launcher = CLIIdentityToken.random()
        var linked = hit()
        linked.entities[object]?.entries[launcher] = .symlink
        let first = try await observe(linked, at: 0)
        #expect(first.items.first?.launchers == 1)
        var partial = hit()
        partial.complete = false
        let added = CLIIdentityToken.random()
        partial.entities[object]?.entries[added] = .symlink
        let firstPartial = try await observe(partial, at: 0.5)
        #expect(firstPartial.items.first?.launchers == 1)
        partial.entities[object]?.entries[added] = nil
        let current = try await observe(partial, at: 1)
        let positive = try #require(current.items.first)
        #expect(positive.confirmed && positive.launchers == 0 && positive.entries == 1)
        #expect(current.lastSuccess == date(1))
        partial.entities[object]?.unavailable = true
        let denied = try await observe(partial, at: 2)
        #expect(denied.lastSuccess == date(1) && denied.items.first?.confirmed == false)
        let targeted = try await context(3)
        #expect(Set(targeted.request.entries) == [launcher, added, entry])
        var checked = absent()
        checked.checkedEntries.insert(launcher)
        try await store.commit(targeted, batch: checked, now: date(3))
        let unconfirmed = await store.history(for: target)
        #expect(unconfirmed.items.first?.missingSince == nil)
        checked.checkedEntries.insert(added)
        let missing = try await observe(checked, at: 4)
        #expect(missing.items.first?.missingSince == date(4))
    }

    @Test func aPartialMovePastTheEntryBudgetNeedsPositiveReconciliation() async throws {
        var group = hit()
        for i in 1..<4096 {
            group.entities[object]?.entries[CLIIdentityToken.digest("old-\(i)")] = .hardLink
        }
        let initial = try await observe(group, at: 0)
        let id = try #require(initial.items.first?.id)
        let moved = CLIIdentityToken.random()
        var part = hit(moved)
        part.complete = false
        let current = try await observe(part, at: 1)
        #expect(current.items.first?.id == id && current.items.first?.entries == 1)
        let limited = try await context(2)
        let former = try #require(group.entities[object]?.entries.keys)
        #expect(limited.request.objects == [object] && Set(limited.request.entries) == Set(former))
        var missing = absent()
        missing.checkedEntries = Set(limited.request.entries)
        try await store.commit(limited, batch: missing, now: date(2))
        let unconfirmed = await store.history(for: target)
        #expect(unconfirmed.items.first?.missingSince == nil)
        var restored = hit(moved)
        restored.checkedEntries = Set(former)
        let rechecked = try await observe(restored, at: 3)
        #expect(rechecked.items.first?.id == id && rechecked.items.first?.confirmed == true)
        let next = try await context(4)
        #expect(next.request.entries == [moved])
        missing.checkedEntries = [moved]
        try await store.commit(next, batch: missing, now: date(4))
        let gone = await store.history(for: target)
        #expect(gone.items.first?.missingSince == date(4))
    }

    @Test func partialEvidenceSurvivesAnAlreadyFullRequest() async throws {
        var baseline = hit()
        for i in 1..<4096 {
            baseline.entities[object]?.entries[CLIIdentityToken.digest("old-\(i)")] = .symlink
        }
        let first = try await observe(baseline, at: 0)
        let original = try #require(first.items.first?.id)
        let moved = CLIIdentityToken.random()
        var partial = hit(moved)
        partial.complete = false
        _ = try await observe(partial, at: 1)

        // The old entries alone consume the whole next request. A newly
        // observed launcher must still be targeted after that page clears.
        let launcher = CLIIdentityToken.random()
        partial.entities[object]?.entries[launcher] = .symlink
        let latest = try await observe(partial, at: 2)
        #expect(latest.items.first?.id == original && latest.items.first?.confirmed == true)
        #expect(latest.items.first?.entries == 2 && latest.items.first?.launchers == 1)
        let prior = try await context(3)
        var present = hit(moved)
        let old = try #require(baseline.entities[object]?.entries.keys)
        #expect(prior.request.entries.count == 4096 && Set(prior.request.entries) == Set(old))
        present.checkedEntries = Set(old)
        try await store.commit(prior, batch: present, now: date(3))

        let current = try await context(4)
        #expect(Set(current.request.entries) == [moved, launcher])
        var missing = absent()
        missing.checkedEntries = [moved]
        try await store.commit(current, batch: missing, now: date(4))
        let incomplete = await store.history(for: target)
        #expect(incomplete.items.first?.missingSince == nil)
        missing.checkedEntries.insert(launcher)
        let reliable = try await observe(missing, at: 80)
        #expect(reliable.items.first?.life == .missing && reliable.items.first?.missingSince == date(80))
        let archived = try await observe(missing, at: 152)
        #expect(archived.items.count == 1 && archived.items.first?.archivedAt == date(152))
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

    @Test func grantIsCheckedAgainAtPublication() async throws {
        let roots = [directory.path]
        let selection = MacCLISelection(folders: roots, files: [])
        let pending = try await CLIScanFolders.$configuredFolders.withValue(roots) {
            let initial = try await store.prepare(store.begin(.local), scope: selection.scope)
            try await store.commit(initial, batch: hit())
            return try await store.prepare(store.begin(.local), scope: selection.scope)
        }
        await CLIScanFolders.$configuredFolders.withValue([]) {
            await #expect(throws: LocalIdentityStore.Failure.stale) {
                try await store.commit(pending, batch: absent())
            }
        }
        await store.finish(pending.ticket)
        let retained = await store.history(for: .local)
        #expect(retained.lastScan == .failed && retained.items.first?.life == .observed)
    }

    @Test func peerChecksCannotRevertANewerReservationOrReviveAReset() async throws {
        let other = LocalIdentityStore(directory: directory)
        let changed = CLIHistoryScope.linux(.init(hostKey: "rotated", account: peer.account))
        let original = CLIHistoryScope.linux(peer)
        let initial = try await store.prepare(store.begin(target), scope: original)
        try await store.commit(initial, batch: hit())
        let late = try #require(await other.beginVerification(device: device))
        let fresh = try await store.prepare(store.begin(target), scope: changed)
        await #expect(throws: LocalIdentityStore.Failure.stale) {
            try await other.verified(original, check: late)
        }
        try await store.commit(fresh, batch: hit(version: "2"))
        let older = try #require(await other.beginVerification(device: device))
        let recent = try #require(await store.beginVerification(device: device))
        try await store.verified(changed, check: recent)
        await #expect(throws: LocalIdentityStore.Failure.stale) {
            try await other.verified(original, check: older)
        }
        let retained = await store.history(for: target)
        #expect(retained.items.first?.version == "2" && retained.items.first?.confirmed == true)
        let delayed = try await store.begin(target)
        let same = try #require(await other.beginVerification(device: device))
        try await other.verified(changed, check: same)
        await #expect(throws: LocalIdentityStore.Failure.stale) {
            try await store.prepare(delayed, scope: original)
        }
        let ready = try await store.prepare(delayed, scope: changed)
        let rotated = try #require(await other.beginVerification(device: device))
        try await other.verified(original, check: rotated)
        await #expect(throws: LocalIdentityStore.Failure.stale) {
            try await store.finishLegacy(ready.ticket)
        }
        await #expect(throws: LocalIdentityStore.Failure.stale) {
            try await store.commit(ready, batch: hit())
        }
        let stale = try #require(await other.beginVerification(device: device))
        try await store.reset(target)
        await #expect(throws: LocalIdentityStore.Failure.stale) {
            try await other.verified(changed, check: stale)
        }
    }

    @Test func connectionEditHidesOldRowsUntilAuthenticated() async throws {
        let scope = CLIHistoryScope.linux(peer)
        let initial = try await store.prepare(store.begin(target), scope: scope)
        let ids = try await store.commit(initial, batch: hit())
        let route = UUID()
        let edited = CLIHistoryTarget.remote(device, route: route)
        let failed = try await store.begin(edited)
        await store.finish(failed)
        let hidden = await LocalIdentityStore(directory: directory).history(for: edited)
        #expect(hidden.items.isEmpty && hidden.lastSuccess == nil && hidden.pausedCount == 1)
        let matching = try #require(await store.beginVerification(device: device, route: route))
        try await store.verified(scope, check: matching)
        let recovered = await store.history(for: edited)
        #expect(recovered.items.first?.id == ids[object] && recovered.items.first?.confirmed == false)
        let previous = await store.history(for: target)
        #expect(previous.items.isEmpty && previous.migration == nil)
        let login = try #require(await store.beginVerification(device: device, route: route))
        try await store.verified(.linux(.init(hostKey: peer.hostKey, account: "different")), check: login)
        let isolated = await store.history(for: edited)
        #expect(isolated.items.isEmpty && isolated.pausedCount == 1 && isolated.migration == nil)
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
        try await store.finishLegacy(account.ticket)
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

    @Test(arguments: [false, true])
    func promotingALinuxChoiceComparesItsProofToTheRelease(edited: Bool) async throws {
        let artifact = CLICatalogTests().records[1]
        let salt = CLIIdentityToken.random()
        let prior = edited ? CLIIdentityToken.random() : artifact.sha256
        let proof = CLIIdentityToken.digest("duo-bound-v1\0\(salt)\0\(prior)")
        let intent = CLIAssociation(product: artifact.product, salt: salt, proof: proof)
        let selected = CLIObservationBatch.Entity(entries: [entry: .regular], proof: proof)
        try await store.associate(context(), root: root, object: object, evidence: selected, intent: intent, now: date(0))
        let first = try #require(await store.history(for: target).items.first)
        #expect(first.association == artifact.product && !first.associationPaused)
        var matched = CLIObservationBatch(root: root, complete: true)
        matched.entities[object] = .init(entries: [entry: .regular], identity: .exact(artifact))
        let promoted = try #require(await observe(matched, at: 1).items.first)
        #expect(promoted.id == first.id && promoted.association == nil && promoted.confirmed)
        #expect(promoted.product == artifact.product && promoted.version == artifact.version)
        #expect(promoted.change == (edited ? .content : nil))
        #expect(try await context(2).request.bindings == nil)
    }

    @Test func bindingProofIsScopedRevocableAndRetiredByNewEvidence() async throws {
        let selection = try await context()
        let token = CLIIdentityToken.random()
        let intent = CLIAssociation(product: .ob, salt: CLIIdentityToken.random(), proof: token)
        var evidence = CLIObservationBatch.Entity(entries: [entry: .regular], identity: nil, proof: token)
        try await store.associate(selection, root: root, object: object, evidence: evidence, intent: intent, now: date(0))
        let tracked = try await context(1)
        let question = try #require(tracked.request.bindings?.objects.first)
        #expect(question.token == object && question.salt == intent.salt && question.salt != tracked.request.scopeSalt)
        let moved = CLIIdentityToken.random()
        evidence.entries = [moved: .regular]
        var change = CLIObservationBatch(root: root, complete: true)
        change.entities[object] = evidence
        try await store.commit(tracked, batch: change, now: date(1))
        let known = try #require(await store.history(for: target).items.first)
        #expect(known.association == .ob && known.change == .renamed && !known.confirmed && known.version == nil)
        let stale = try await context(2)
        try await store.removeAssociation(target, id: intent.id)
        let json = directory.appending(path: device.uuidString + ".json")
        let bytes = String(decoding: try Data(contentsOf: json), as: UTF8.self)
        #expect(!bytes.contains(token) && !bytes.contains(intent.salt) && !bytes.contains(object))
        let attempt = change
        await #expect(throws: LocalIdentityStore.Failure.self) {
            try await store.commit(stale, batch: attempt, now: date(3))
        }
        try await store.associate(context(4), root: root, object: object, evidence: evidence, intent: intent, now: date(4))
        change.entities[object]?.proof = CLIIdentityToken.random()
        let altered = try await observe(change, at: 5)
        #expect(altered.items.first?.associationPaused == true)
        let paused = try await context(6)
        #expect(paused.request.bindings == nil)
        change.entities[object]?.proof = token
        let reverted = try await observe(change, at: 7)
        #expect(reverted.items.first?.associationPaused == true)
        try await store.associate(context(8), root: root, object: object, evidence: evidence, intent: intent, now: date(8))
        let actual = try await observe(hit(moved), at: 9)
        #expect(actual.associationCount == 0 && actual.items.first?.product == .fx)
        #expect(actual.items.first?.confirmed == true && actual.items.first?.change == .otherProduct)
        let trusted = try await context(10)
        #expect(trusted.request.bindings == nil)
    }

    @Test func aMissingObjectPausesItsChoiceWhileAnEntryIsStillDeferred() async throws {
        let intent = CLIAssociation(product: .ob, salt: CLIIdentityToken.random(), proof: CLIIdentityToken.random())
        var file = CLIObservationBatch.Entity(entries: [entry: .regular], proof: intent.proof)
        try await store.associate(context(), root: root, object: object, evidence: file, intent: intent, now: date(0))
        for i in 1..<4096 { file.entries[CLIIdentityToken.digest("link-\(i)")] = .hardLink }
        var group = CLIObservationBatch(root: root, complete: true)
        group.entities[object] = file
        _ = try await observe(group, at: 1)
        let latest = CLIIdentityToken.random()
        let selected = CLIObservationBatch.Entity(entries: [latest: .regular], proof: intent.proof)
        try await store.associate(context(2), root: root, object: object, evidence: selected, intent: intent, now: date(2))
        let page = try await context(3)
        #expect(page.request.objects == [object] && Set(page.request.entries) == Set(file.entries.keys))
        #expect(page.request.bindings?.objects.first?.salt == intent.salt)
        var missing = absent()
        missing.checkedEntries = Set(page.request.entries)
        try await store.commit(page, batch: missing, now: date(3))
        let paused = try #require(await store.history(for: target).items.first)
        #expect(paused.associationPaused && paused.life == .observed && paused.missingSince == nil)
        let restored = try await context(4)
        #expect(restored.request.bindings == nil)
        group.entities[object] = selected
        group.checkedEntries = Set(restored.request.entries)
        try await store.commit(restored, batch: group, now: date(4))
        #expect(await store.history(for: target).items.first?.associationPaused == true)
        let next = try await context(5)
        #expect(next.request.entries == [latest])
    }

    @Test func anOldEntryCanLeadToAnotherPagesUnchallengedObject() throws {
        var generation = CLIHistoryGeneration(scope: .linux(peer))
        generation.root = root
        let first = String(repeating: "1", count: 64)
        let next = String(repeating: "2", count: 64)
        let other = CLIIdentityToken.random()
        let binding = CLIAssociation(product: .ob, salt: CLIIdentityToken.random(), proof: CLIIdentityToken.random())
        let links = CLIObservationBatch.Entity(entries: [entry: .regular, other: .hardLink], proof: binding.proof)
        generation.associate(next, evidence: links, intent: binding, scan: CLIIdentityToken.random(), now: date(1))
        var old: [String: LinuxObservation.LinkKind] = [entry: .regular]
        for i in 1..<4096 { old[CLIIdentityToken.digest("alias-\(i)")] = .hardLink }
        generation.active[first] = .init(entries: old, identity: .signature(.fx, version: "1"),
                                         lastSeen: date(0), scanID: CLIIdentityToken.random())
        let page = generation.context(.init(target: target, scanID: CLIIdentityToken.random()))
        #expect(page.request.objects == [first] && Set(page.request.entries) == Set(old.keys))
        #expect(page.request.bindings == nil)
        var report = CLIObservationBatch(root: root, complete: true)
        report.missing = [first]
        report.checkedEntries = Set(old.keys)
        report.entities[next] = .init(entries: [entry: .regular])
        _ = generation.apply(report, request: page.request, at: date(2))
        let retained = try #require(generation.active[next])
        #expect(retained.entries == links.entries && retained.intent?.paused == false && retained.lastSeen == date(1))
        let following = generation.context(.init(target: target, scanID: CLIIdentityToken.random()))
        #expect(following.request.objects == [next] && Set(following.request.entries) == [entry, other])
        #expect(following.request.bindings?.objects.first?.salt == binding.salt)
        // A schema 4 peer without binding support can observe the object
        // on its own page but cannot supply the requested proof.
        report.missing = []
        report.checkedEntries = [entry, other]
        report.entities[next] = .init(entries: links.entries)
        _ = generation.apply(report, request: following.request, at: date(3))
        #expect(generation.active[next]?.intent?.paused == true)
    }

    @Test func aProofMismatchPausesTheAssociationEvenWithTooManyUnresolvedEntries() async throws {
        let intent = CLIAssociation(product: .ob, salt: CLIIdentityToken.random(), proof: CLIIdentityToken.random())
        var file = CLIObservationBatch.Entity(entries: [entry: .regular], proof: intent.proof)
        try await store.associate(context(), root: root, object: object, evidence: file, intent: intent, now: date(0))
        for i in 1..<4096 {
            file.entries[CLIIdentityToken.digest("alias-\(i)")] = .hardLink
        }
        var group = CLIObservationBatch(root: root, complete: true)
        group.entities[object] = file
        let first = try await observe(group, at: 1)
        #expect(first.items.first?.entries == 4096 && first.items.first?.associationPaused == false)
        let moved = CLIIdentityToken.random()
        group.complete = false
        group.entities[object]?.entries = [moved: .regular]
        let partial = try await observe(group, at: 2)
        #expect(partial.items.first?.entries == 1 && partial.items.first?.id == first.items.first?.id)

        let challenge = try await context(3)
        #expect(Set(challenge.request.entries) == Set(file.entries.keys))
        #expect(challenge.request.bindings?.objects.first?.salt == intent.salt)
        group.entities[object]?.proof = CLIIdentityToken.random()
        try await store.commit(challenge, batch: group, now: date(3))
        let paused = await store.history(for: target)
        #expect(paused.items.first?.associationPaused == true && paused.items.first?.missingSince == nil)
        let next = try await context(4)
        #expect(next.request.bindings == nil)
        group.complete = true
        group.checkedEntries = Set(next.request.entries)
        group.entities[object]?.proof = nil
        try await store.commit(next, batch: group, now: date(4))
        let recovered = await store.history(for: target)
        #expect(recovered.items.first?.associationPaused == true && recovered.items.first?.confirmed == false)
        #expect(try await context(5).request.entries == [moved])
    }

    @Test func withdrawalAndConnectionEditsInvalidatePendingAssociationActions() async throws {
        let roots = [directory.path]
        let selection = MacCLISelection(folders: roots, files: [])
        let pending = try await CLIScanFolders.$configuredFolders.withValue(roots) {
            try await store.prepare(store.begin(.local), scope: selection.scope)
        }
        let intent = CLIAssociation(product: .ob, salt: CLIIdentityToken.random(), proof: CLIIdentityToken.random())
        let file = CLIObservationBatch.Entity(entries: [entry: .regular], proof: intent.proof)
        await CLIScanFolders.$configuredFolders.withValue([]) {
            await #expect(throws: LocalIdentityStore.Failure.stale) {
                try await store.associate(pending, root: root, object: object, evidence: file, intent: intent)
            }
        }
        await store.finish(pending.ticket)
        #expect(await store.history(for: .local).associationCount == 0)

        try await store.associate(context(), root: root, object: object, evidence: file, intent: intent, now: date(0))
        let route = UUID()
        let edited = CLIHistoryTarget.remote(device, route: route)
        let hidden = await store.history(for: edited)
        #expect(hidden.items.isEmpty && hidden.associationCount == 0 && hidden.pausedCount == 1)
        let matching = try #require(await store.beginVerification(device: device, route: route))
        try await store.verified(.linux(peer), check: matching)
        await #expect(throws: LocalIdentityStore.Failure.stale) {
            try await store.removeAssociation(target, id: intent.id)
        }
        await #expect(throws: LocalIdentityStore.Failure.stale) {
            try await store.removeAllAssociations(target)
        }
        #expect(await store.history(for: edited).items.first?.associationID == intent.id)
        try await store.removeAssociation(edited, id: intent.id)
        #expect(await store.history(for: edited).associationCount == 0)
    }

    @Test func onlyExplicitSameAccountMigrationCanResumeAnAssociationChallenge() async throws {
        let intent = CLIAssociation(product: .ob, salt: CLIIdentityToken.random(), proof: CLIIdentityToken.random())
        let file = CLIObservationBatch.Entity(entries: [entry: .regular], proof: intent.proof)
        try await store.associate(context(), root: root, object: object, evidence: file, intent: intent, now: date(0))
        let rotated = LinuxSSHIdentity(hostKey: "fixture-b", account: peer.account)
        let fresh = try await context(1, peer: rotated)
        #expect(fresh.request.bindings == nil && fresh.request.objects.isEmpty && fresh.request.entries.isEmpty)
        await store.finish(fresh.ticket)
        let grant = try #require(await store.history(for: target).migration)
        try await store.migrate(device: device, generation: grant, peer: rotated)
        let migrated = try await context(2, peer: rotated)
        #expect(migrated.request.bindings?.objects.first?.salt == intent.salt)

        let other = LinuxSSHIdentity(hostKey: rotated.hostKey, account: "other-user")
        let unrelated = try await context(3, peer: other)
        #expect(unrelated.request.bindings == nil && unrelated.request.objects.isEmpty && unrelated.request.entries.isEmpty)
        await store.finish(unrelated.ticket)
        let hidden = await store.history(for: target)
        #expect(hidden.migration == nil && hidden.items.isEmpty && hidden.associationCount == 1)
        try await store.removeAllAssociations(target)
        let bytes = try String(contentsOf: directory.appending(path: device.uuidString + ".json"), encoding: .utf8)
        #expect(!bytes.contains(intent.salt) && !bytes.contains(intent.proof) && !bytes.contains(object))
        #expect(await store.history(for: target).associationCount == 0)
    }

    @Test func migrateV1WithoutFabricatingAssociationsOrEvents() async throws {
        let initial = try await observe(hit(), at: 0)
        let id = try #require(initial.items.first?.id)
        let file = directory.appending(path: device.uuidString + ".json")
        var data = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        data["version"] = 1
        try JSONSerialization.data(withJSONObject: data).write(to: file)
        let original = await store.history(for: target)
        #expect(!original.readOnly && original.items.first?.id == id && original.associationCount == 0)
        let next = try await observe(hit(), at: 1)
        #expect(next.items.first?.id == id && next.items.first?.life == .observed && next.associationCount == 0)
        let upgraded = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        #expect(upgraded["version"] as? Int == 2)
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
        for corrupt in [Data("{".utf8), Data(#"{"version":3,"suspended":[]}"#.utf8)] {
            try corrupt.write(to: url)
            let read = await store.history(for: target)
            #expect(read.readOnly)
            await #expect(throws: (any Error).self) { try await store.reset(target) }
            #expect(try Data(contentsOf: url) == corrupt)
        }
    }
}
