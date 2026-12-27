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
        try require(incomplete.lastSuccess == time(2) && incomplete.lastScan == .partial)
        let skipped = try await round(6, unchecked)
        try require(incomplete.items.first?.missingSince == nil && skipped.items.first?.missingSince == nil)
        let start = try await round(7, absent)
        let early = try await round(78.999, absent)
        let budget = try await round(79, partial)
        try require(start.items.first?.missingSince == time(7) && early.items.first?.life == .missing
                    && budget.items.first?.life == .missing)
        let legacy = try await prepare(80)
        try await other.finishLegacy(legacy.ticket)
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
        guard let late = await store.beginVerification(device: device) else { throw Failure.unexpected(#line) }
        let other = try await store.prepare(store.begin(.remote(UUID())), scope: scope)
        try require(other.request.scopeSalt != initial.request.scopeSalt && other.request.objects.isEmpty)
        let changed = try await store.prepare(store.begin(target), scope: .linux(rotated))
        try require(changed.request.scopeSalt != initial.request.scopeSalt && changed.request.objects.isEmpty)
        do {
            try await store.verified(scope, check: late)
            throw Failure.unexpected(#line)
        } catch LocalIdentityStore.Failure.stale {}
        await store.finish(changed.ticket)
        guard let older = await store.beginVerification(device: device),
              let later = await store.beginVerification(device: device) else { throw Failure.unexpected(#line) }
        try await store.verified(.linux(rotated), check: later)
        do {
            try await store.verified(scope, check: older)
            throw Failure.unexpected(#line)
        } catch LocalIdentityStore.Failure.stale {}
        print("CASE late-connection-cannot-revert-peer")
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
        let broken = await scan(roots)
        let remaining = broken.items.first { $0.id == id }
        try require(broken.lastScan == .partial && remaining?.confirmed == true
                    && remaining?.launchers == 0 && remaining?.entries == 1)
        try fm.removeItem(at: hard)
        let dangling = await scan(roots)
        try require(dangling.lastScan == .partial && dangling.items.allSatisfy { $0.missingSince == nil })
        try fm.removeItem(at: link)
        let gone = await scan(roots)
        try require(gone.items.first { $0.id == id }?.life == .missing)
        let bytes = try Data(contentsOf: copy)
        try require(bytes == file.standardOutput)
        do {
            try await CLIScanFolders.$configuredFolders.withValue(roots) {
                try await store.associate(CLIFileSelection(copy), with: .codex, scanner: scanner)
            }
            throw Failure.unexpected(#line)
        } catch CLIAssociationError.alreadyIdentified {}
        try require(await store.history(for: .local).associationCount == 0)
        let withdrawn = await scan([])
        try require(withdrawn.items.isEmpty && withdrawn.pausedCount == 2)
        print("CASE mac-provider-history-and-withdrawal")

        // Replace at one path twice. First use a new file, then an independent
        // copy which was already observed at a different path.
        try await store.reset(.local)
        let installed = await scan(roots)
        guard let originalID = installed.items.first?.id else { throw Failure.unexpected(#line) }
        try fm.copyItem(at: copy, to: first)
        try require(rename(first.path, copy.path) == 0)
        _ = await scan(roots)
        let reader = LocalIdentityStore(directory: store.directory)
        let fresh = await reader.history(for: .local)
        guard let replacement = fresh.items.first(where: { $0.confirmed }) else { throw Failure.unexpected(#line) }
        try require(replacement.id != originalID && replacement.change == .replaced && replacement.product == .fx
                    && fresh.items.first { $0.id == originalID }?.life == .missing)
        try fm.copyItem(at: copy, to: moved)
        let pair = await scan(roots)
        guard let second = pair.items.first(where: { $0.confirmed && $0.id != replacement.id }) else {
            throw Failure.unexpected(#line)
        }
        try require(second.change == nil)
        try require(rename(moved.path, copy.path) == 0)
        _ = await scan(roots)
        let swapped = await reader.history(for: .local)
        let winner = swapped.items.first { $0.confirmed }
        try require(swapped.items.count == 3 && winner?.id == second.id && winner?.change == .replaced
                    && swapped.items.first { $0.id == replacement.id }?.life == .missing)
        print("CASE same-entry-replacement-history")

        let selection = MacCLISelection(folders: roots, files: [scanner.conventionalPath.path])
        let pending = try await CLIScanFolders.$configuredFolders.withValue(roots) {
            try await store.prepare(store.begin(.local), scope: selection.scope)
        }
        guard let anchor = pending.request.priorRoot, !pending.request.objects.isEmpty else {
            throw Failure.unexpected(#line)
        }
        var absent = CLIObservationBatch(root: anchor, complete: true)
        absent.missing = Set(pending.request.objects)
        absent.checkedEntries = Set(pending.request.entries)
        do {
            _ = try await CLIScanFolders.$configuredFolders.withValue([]) {
                try await store.commit(pending, batch: absent)
            }
            throw Failure.unexpected(#line)
        } catch LocalIdentityStore.Failure.stale { await store.finish(pending.ticket) }
        let retained = await reader.history(for: .local)
        try require(retained.lastScan == .failed && retained.lastSuccess == swapped.lastSuccess
                    && retained.items.first { $0.id == second.id }?.life == .observed)
        print("CASE revoke-grant-before-publication")

        // A launcher first seen during a partial scan may itself break
        // before the next complete scan. It must still be rechecked.
        try await store.reset(.local)
        let otherLink = folder.appending(path: "second-launcher")
        try fm.createSymbolicLink(atPath: link.path, withDestinationPath: copy.lastPathComponent)
        let baseline = await scan(roots)
        guard let live = baseline.items.first, live.confirmed, live.launchers == 1 else {
            throw Failure.unexpected(#line)
        }
        try fm.moveItem(at: copy, to: first)
        try fm.createSymbolicLink(atPath: otherLink.path, withDestinationPath: first.lastPathComponent)
        let one = await scan(roots)
        try require(one.lastScan == .partial && one.items.first?.id == live.id
                    && one.items.first?.launchers == 1 && one.items.first?.confirmed == true)
        try fm.removeItem(at: link)
        try fm.moveItem(at: first, to: moved)
        let two = await scan(roots)
        try require(two.lastScan == .partial && two.items.first?.id == live.id
                    && two.items.first?.launchers == 0 && two.items.first?.confirmed == true)
        try fm.removeItem(at: moved)
        _ = await scan(roots)
        let danglingSecond = await reader.history(for: .local)
        try require(danglingSecond.lastScan == .partial && danglingSecond.items.first?.id == live.id
                    && danglingSecond.items.first?.missingSince == nil && danglingSecond.items.first?.confirmed == false)
        try fm.removeItem(at: otherLink)
        let cleared = await scan(roots)
        try require(cleared.lastScan == .complete && cleared.items.first?.life == .missing)
        print("CASE consecutive-partial-entry-evidence")

        // Each listing has at most 2,050 children, but the two sets of
        // launchers and their targets span 4,098 distinct entry tokens.
        try await store.reset(.local)
        try file.standardOutput.write(to: first)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: first.path)
        let earlier = (0..<2048).map { folder.appending(path: "early-\($0)") }
        let newer = (0..<2048).map { folder.appending(path: "new-\($0)") }
        for url in earlier {
            try fm.createSymbolicLink(atPath: url.path, withDestinationPath: first.lastPathComponent)
        }
        let many = await scan(roots)
        guard let tracked = many.items.first, tracked.confirmed, tracked.launchers == 2048,
              many.lastScan == .complete else { throw Failure.unexpected(#line) }
        try fm.moveItem(at: first, to: moved)
        for url in earlier.dropFirst() { try fm.removeItem(at: url) }
        for url in newer {
            try fm.createSymbolicLink(atPath: url.path, withDestinationPath: moved.lastPathComponent)
        }
        let full = await scan(roots)
        try require(full.lastScan == .partial && full.items.first?.confirmed == true
                    && full.items.first?.id == tracked.id && full.items.first?.launchers == 2048)
        for url in newer { try fm.removeItem(at: url) }
        try fm.createSymbolicLink(atPath: link.path, withDestinationPath: moved.lastPathComponent)
        _ = await scan(roots)
        let latest = await reader.history(for: .local)
        try require(latest.lastScan == .partial && latest.items.first?.confirmed == true
                    && latest.items.first?.id == tracked.id && latest.items.first?.launchers == 1)
        try fm.removeItem(at: earlier[0])
        try fm.moveItem(at: moved, to: copy)
        let reconciled = await scan(roots)
        try require(reconciled.items.first?.id == tracked.id && reconciled.items.first?.confirmed == true)
        try fm.removeItem(at: copy)
        _ = await scan(roots)
        let unresolved = await reader.history(for: .local)
        try require(unresolved.lastScan == .partial && unresolved.items.first?.id == tracked.id
                    && unresolved.items.first?.missingSince == nil && unresolved.items.first?.confirmed == false)
        try fm.removeItem(at: link)
        let removed = await scan(roots)
        try require(removed.lastScan == .complete && removed.items.first?.id == tracked.id
                    && removed.items.first?.life == .missing)
        print("CASE launcher-added-after-request-limit")

        // An unrelated dangling launcher makes a genuine replacement partial.
        // Removing only that launcher cannot turn the replacement into a rename.
        try await store.reset(.local)
        try file.standardOutput.write(to: moved)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: moved.path)
        let single = await scan(roots)
        guard let known = single.items.first, known.confirmed else { throw Failure.unexpected(#line) }
        try fm.copyItem(at: moved, to: copy)
        try fm.copyItem(at: moved, to: first)
        try fm.createSymbolicLink(atPath: link.path, withDestinationPath: first.lastPathComponent)
        let three = await scan(roots)
        try require(three.lastScan == .complete && three.items.filter(\.confirmed).count == 3)
        try require(rename(moved.path, copy.path) == 0)
        try fm.removeItem(at: first)
        let during = await scan(roots)
        try require(during.lastScan == .partial && during.items.first { $0.id == known.id }?.change == .replaced
                    && during.items.allSatisfy { $0.missingSince == nil })
        try fm.removeItem(at: link)
        _ = await scan(roots)
        let after = await reader.history(for: .local)
        try require(after.lastScan == .complete && after.items.filter { $0.life == .missing }.count == 2
                    && after.items.first { $0.confirmed }?.id == known.id
                    && after.items.first { $0.confirmed }?.change == .replaced)
        try fm.moveItem(at: copy, to: first)
        let later = await scan(roots)
        try require(later.items.first { $0.confirmed }?.id == known.id
                    && later.items.first { $0.confirmed }?.change == .renamed)
        print("CASE partial-replacement-remains-replacement")
        try await providerChange(in: home.appending(path: "provider"), release: file.standardOutput)
    }

    /// A verified product may lose its signature in place. An independently
    /// chosen file can disappear during that same complete scan.
    private static func providerChange(in home: URL, release: Data) async throws {
        let fm = FileManager.default
        let folder = home.appending(path: "bin", directoryHint: .isDirectory)
        let roots = [folder.path]
        let store = LocalIdentityStore(directory: home.appending(path: "state"))
        let scanner = FxScanner(home: home, readVersion: { _ in fatalError("Unexpected execution") })
        let provider = scanner.conventionalPath
        let chosen = folder.appending(path: "private-choice")
        let script = Data("#!/bin/sh\nexit 99\n".utf8)
        for (path, bytes) in [(provider, release), (chosen, script)] {
            try fm.createDirectory(at: path.deletingLastPathComponent(), withIntermediateDirectories: true)
            try bytes.write(to: path)
            try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: path.path)
        }
        let marker = "0081;00000000;DuoAcceptance;"
        try require(setxattr(provider.path, "com.apple.quarantine", marker, marker.utf8.count, 0, 0) == 0)
        func refresh() async -> CLIHistory {
            _ = await CLIScanFolders.$configuredFolders.withValue(roots) {
                await FxProvider().observe(scanner: scanner, store: store)
            }
            return await store.history(for: .local)
        }
        try await CLIScanFolders.$configuredFolders.withValue(roots) {
            try await store.associate(CLIFileSelection(chosen), with: .codex, scanner: scanner)
        }
        let initial = await refresh()
        guard let automatic = initial.items.first(where: { $0.confirmed && $0.product == .fx }),
              let manual = initial.items.first(where: { $0.association == .codex && !$0.associationPaused }),
              let original = LocalCLIFile(provider.path) else { throw Failure.unexpected(#line) }
        let edit = try FileHandle(forWritingTo: provider)
        try edit.truncate(atOffset: 0)
        try edit.write(contentsOf: script)
        try edit.close()
        try require(LocalCLIFile(provider.path)?.object == original.object)
        try fm.removeItem(at: chosen)
        let changed = await refresh()
        try require(changed.lastScan == .complete)
        try require(changed.items.contains { $0.id == automatic.id && $0.change == .content && !$0.confirmed })
        guard let missing = changed.items.first(where: { $0.id == manual.id }) else { throw Failure.unexpected(#line) }
        try require(missing.life == .missing && missing.missingSince != nil && missing.associationPaused)
        try require(try Data(contentsOf: provider) == script && FxScanner.hasQuarantine(provider))
        print("CASE automatic-change-and-missing-choice")
    }
}
