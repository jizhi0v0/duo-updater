import Darwin
import Foundation

/// Tests live in the exported Release build. No state belongs to a real
/// device. The app driver sets a separate state directory before first use.
public enum HistorySamples {
    private enum Failure: Error { case unexpected(Int) }
    private static func require(_ value: Bool, _ line: Int = #line) throws {
        guard value else { throw Failure.unexpected(line) }
    }

    public static func verify(root: URL, manifest: LinuxCLIManifest) async throws {
        try require(LocalIdentityStore.shared.directory.path.hasPrefix(root.path + "/"))
        try await lifetime(in: root.appending(path: "time"))
        try await scopes(in: root.appending(path: "scopes"))
        try await mac(in: root.appending(path: "mac"), archive: manifest.directory.appending(path: "fx.tar.gz"))
    }

    private static func lifetime(in directory: URL) async throws {
        let store = LocalIdentityStore(directory: directory)
        let other = LocalIdentityStore(directory: directory)
        let scope = CLIHistoryScope.linux(.init(hostKey: "test", account: "user"))
        let target = CLIHistoryTarget.remote(UUID())
        let origin = Date(timeIntervalSince1970: 1_750_000_000)
        func time(_ h: Double) -> Date { origin.addingTimeInterval(h * 3600) }
        let object = CLIIdentityToken.random()
        let entry = CLIIdentityToken.random()
        let root = CLIIdentityToken.random()
        var match = CLIObservationBatch(root: root, complete: true)
        match.entities[object] = .init(entries: [entry: .regular], identity: .signature(.fx, version: nil))
        var absent = CLIObservationBatch(root: root, complete: true)
        absent.missing = [object]
        absent.checkedEntries = [entry]
        func prepare(_ h: Double) async throws -> CLIHistoryContext {
            try await other.prepare(store.begin(target, now: time(h)), scope: scope)
        }
        func round(_ h: Double, _ batch: CLIObservationBatch) async throws -> CLIHistory {
            try await store.commit(prepare(h), batch: batch, now: time(h))
            return await other.history(for: target)
        }
        let initial = try await round(0, match)
        guard let id = initial.items.first?.id else { throw Failure.unexpected(#line) }
        let stale = try await prepare(1)
        let current = try await prepare(2)
        try require(current.request.objects == [object] && current.request.entries == [entry])
        try require(current.request.scopeSalt == stale.request.scopeSalt && current.request.priorRoot == root)
        try await store.commit(current, batch: match, now: time(2))
        for duplicate in [current, stale] {
            do {
                try await other.commit(duplicate, batch: absent, now: time(3))
                throw Failure.unexpected(#line)
            } catch LocalIdentityStore.Failure.stale {}
        }
        let pending = try await prepare(4)
        let cancellation = absent
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            do {
                try await other.commit(pending, batch: cancellation)
                throw Failure.unexpected(#line)
            } catch is CancellationError { await other.finish(pending.ticket) }
        }
        try await task.value
        let failed = await store.history(for: target)
        try require(failed.items.first?.life == .observed && failed.lastSuccess == time(2)
                    && failed.lastScan == .failed && failed.items.first?.confirmed == false)
        print("CASE ordered-atomic-commit")

        var partial = absent
        partial.complete = false
        var unchecked = absent
        unchecked.checkedEntries = []
        let incomplete = try await round(5, partial)
        let skipped = try await round(6, unchecked)
        try require(incomplete.items.first?.missingSince == nil && skipped.items.first?.missingSince == nil)
        let start = try await round(7, absent)
        let early = try await round(78.999, absent)
        let budget = try await round(79, partial)
        try require(start.items.first?.missingSince == time(7) && early.items.first?.life == .missing
                    && budget.items.first?.life == .missing)
        let legacy = try await prepare(80)
        await other.finish(legacy.ticket, legacy: true)
        let old = await store.history(for: target)
        try require(old.items.first?.life == .missing && old.lastScan == .legacy)
        let archived = try await round(81, absent)
        let again = try await round(82, absent)
        try require(archived.items.first?.archivedAt == time(81) && again.items.count == 1
                    && again.items.first?.archivedAt == time(81))
        print("CASE reliable-72-hour-boundary")

        let returned = try await round(83, match)
        let lost = try await round(84, absent)
        let restored = try await round(85, match)
        try require(returned.items.first?.id != id && lost.items.first?.missingSince == time(84)
                    && restored.items.first?.id != returned.items.first?.id
                    && restored.items.filter { $0.life == .ended }.count == 1)
        let restarted = try await round(86, absent)
        let exact = try await round(158, absent)
        try require(restarted.items.first?.missingSince == time(86) && exact.items.first?.archivedAt == time(158))
        let pruned = try await round(158 + 90 * 24, match)
        try require(pruned.items.count == 1 && pruned.items.first?.life == .observed)
        let offline = try await store.begin(target, now: time(158 + 270 * 24))
        await store.finish(offline)
        let clean = await other.history(for: target)
        try require(clean.items.isEmpty && clean.lastScan == .failed)
        print("CASE reinstall-restart-and-retention")
    }

    private static func scopes(in directory: URL) async throws {
        let store = LocalIdentityStore(directory: directory)
        let device = UUID()
        let target = CLIHistoryTarget.remote(device)
        let first = LinuxSSHIdentity(hostKey: "host-before", account: "account-fixture")
        let rotated = LinuxSSHIdentity(hostKey: "host-after", account: first.account)
        let stranger = LinuxSSHIdentity(hostKey: rotated.hostKey, account: "other-account")
        let scope = CLIHistoryScope.linux(first)
        let initial = try await store.prepare(store.begin(target), scope: scope)
        var hit = CLIObservationBatch(root: CLIIdentityToken.random(), complete: true)
        let key = CLIIdentityToken.random()
        hit.entities[key] = .init(entries: [CLIIdentityToken.random(): .regular], identity: .signature(.fx, version: "1"))
        let ids = try await store.commit(initial, batch: hit)
        let other = try await store.prepare(store.begin(.remote(UUID())), scope: scope)
        try require(other.request.scopeSalt != initial.request.scopeSalt && other.request.objects.isEmpty)
        let changed = try await store.prepare(store.begin(target), scope: .linux(rotated))
        try require(changed.request.scopeSalt != initial.request.scopeSalt && changed.request.objects.isEmpty)
        await store.finish(changed.ticket)
        let paused = await store.history(for: target)
        guard let grant = paused.migration else { throw Failure.unexpected(#line) }
        try require(paused.pausedCount == 1 && paused.items.isEmpty)
        do {
            try await store.migrate(device: device, generation: grant, peer: stranger)
            throw Failure.unexpected(#line)
        } catch LocalIdentityStore.Failure.stale {}
        try await store.migrate(device: device, generation: grant, peer: rotated)
        let restored = await store.history(for: target)
        try require(restored.items.first?.id == ids[key] && restored.items.first?.confirmed == false)
        let account = try await store.prepare(store.begin(target), scope: .linux(stranger))
        await store.finish(account.ticket)
        let blocked = await store.history(for: target)
        try require(blocked.items.isEmpty && blocked.migration == nil && blocked.pausedCount == 1)
        print("CASE account-and-host-isolation")

        let file = directory.appending(path: device.uuidString + ".json")
        let text = String(decoding: try Data(contentsOf: file), as: UTF8.self)
        try require(!text.contains(first.hostKey) && !text.contains(first.account) && text.contains(key))
        let attributes = try FileManager.default.attributesOfItem(atPath: file.path)
        try require(attributes[.posixPermissions] as? Int == 0o600)
        try await store.reset(target)
        let cleared = String(decoding: try Data(contentsOf: file), as: UTF8.self)
        try require(!cleared.contains(key) && !cleared.contains(initial.request.scopeSalt))
        for bytes in [Data("invalid".utf8), Data(#"{"version":999,"suspended":[]}"#.utf8)] {
            try bytes.write(to: file)
            let read = await store.history(for: target)
            try require(read.readOnly)
            do {
                try await store.reset(target)
                throw Failure.unexpected(#line)
            } catch is DecodingError {} catch LocalIdentityStore.Failure.readOnly {}
            let saved = try Data(contentsOf: file)
            try require(saved == bytes)
        }
        print("CASE private-reset-and-read-only-recovery")
    }

    public static func damageFixture(root: URL, device: UUID) throws -> URL {
        let directory = LocalIdentityStore.shared.directory
        try require(directory.path.hasPrefix(root.path + "/"))
        let file = directory.appending(path: device.uuidString + ".json")
        try require(FileManager.default.fileExists(atPath: file.path))
        try Data("{".utf8).write(to: file)
        return file
    }

    private static func mac(in home: URL, archive: URL) async throws {
        let file = try await ChildProcess.run("/usr/bin/tar", ["-xOzf", archive.path, "fx"],
            deadline: .init(terminateAfter: .seconds(10), killAfter: .seconds(11)),
            onCancel: .terminateChild, outputLimits: .init(stdout: 10 << 20, stderr: 16384))
        try require(file.succeeded && !file.timedOut && !file.standardOutput.isEmpty)
        let store = LocalIdentityStore(directory: home.appending(path: "state"))
        let scanner = FxScanner(home: home, readVersion: { _ in fatalError("Passive file execution") })
        let folder = home.appending(path: "bin", directoryHint: .isDirectory)
        let first = folder.appending(path: "private-initial")
        let moved = folder.appending(path: "private-moved")
        let copy = folder.appending(path: "private-copy")
        let hard = folder.appending(path: "hard")
        let link = folder.appending(path: "launcher")
        let fm = FileManager.default
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        try file.standardOutput.write(to: first)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: first.path)
        func scan(_ roots: [String]) async -> CLIHistory {
            _ = await CLIScanFolders.$configuredFolders.withValue(roots) {
                await FxProvider().observe(scanner: scanner, store: store)
            }
            return await store.history(for: .local)
        }
        let roots = [folder.path]
        let original = await scan(roots)
        guard let id = original.items.first?.id else { throw Failure.unexpected(#line) }
        try fm.moveItem(at: first, to: moved)
        let renamed = await scan(roots)
        try require(renamed.items.first?.change == .renamed && renamed.items.first?.id == id)
        try fm.copyItem(at: moved, to: copy)
        try fm.linkItem(at: moved, to: hard)
        try fm.createSymbolicLink(atPath: link.path, withDestinationPath: moved.lastPathComponent)
        let before = [moved, copy, hard].map { LocalCLIFile($0.path) }
        let linked = await scan(roots)
        let item = linked.items.first { $0.id == id }
        try require(item?.hardLinks == 1 && item?.launchers == 1 && linked.items.count == 2)
        try require(before == [moved, copy, hard].map { LocalCLIFile($0.path) })
        try fm.removeItem(at: moved)
        try fm.removeItem(at: hard)
        let dangling = await scan(roots)
        try require(dangling.lastScan == .partial && dangling.items.allSatisfy { $0.missingSince == nil })
        try fm.removeItem(at: link)
        let gone = await scan(roots)
        try require(gone.items.first { $0.id == id }?.life == .missing)
        let bytes = try Data(contentsOf: copy)
        try require(bytes == file.standardOutput)
        let withdrawn = await scan([])
        try require(withdrawn.items.isEmpty && withdrawn.pausedCount == 2)
        print("CASE mac-provider-history-and-withdrawal")
    }
}
