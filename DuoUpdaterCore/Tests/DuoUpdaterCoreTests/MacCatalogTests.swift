import CryptoKit
import Foundation
import Testing
@testable import DuoUpdaterCore

@Suite struct MacCatalogTests {
    private let release = CLICatalogTests()
    private var home: URL { release.root.deletingLastPathComponent().appending(path: release.root.lastPathComponent + "-home") }
    private var folder: URL { home.appending(path: "bin", directoryHint: .isDirectory) }
    private var store: LocalIdentityStore {
        .init(directory: home.appending(path: "history"), catalog: release.cache)
    }
    private var binary: Data {
        Data([0xcf, 0xfa, 0xed, 0xfe, 0x0c, 0, 0, 1]) + Data(repeating: 0, count: 1016)
    }
    private var scanner: FxScanner {
        var scanner = FxScanner(home: home, checkSignature: { _ in .invalid }, readVersion: { _ in
            Issue.record("Catalog recognition ran a candidate")
            return nil
        })
        scanner.checkIdentifier = { _ in false }
        return scanner
    }

    private func make(_ name: String, _ contents: Data) throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appending(path: name)
        try contents.write(to: file)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
        return file
    }

    private func artifact(_ platform: String = "arm64", bytes: Data? = nil) -> CLIArtifact {
        let contents = bytes ?? binary
        return .init(product: .codex, platform: .macOS, architecture: platform, version: "1.2.3",
                     sha256: SHA256.hash(data: contents).map { String(format: "%02x", $0) }.joined(),
                     size: contents.count, publisher: "example/tool")
    }

    private func observe(_ probe: FxScanner? = nil) async -> CLIHistory {
        let sightings = await CLIScanFolders.$configuredFolders.withValue([folder.path]) {
            await FxProvider().observe(scanner: probe ?? scanner, store: store)
        }
        if probe == nil { #expect(sightings.isEmpty) }
        return await store.history(for: .local)
    }

    @Test func localSelectionAndRefusalRequireTheInspectedCatalog() async throws {
        let file = try make("selected", binary)
        let stamp = try #require(LocalCLIFile(file.path))
        let cache = release.cache
        let incoming = try release.signed(5, [artifact()] + release.records)
        let outgoing = try release.signed(6)
        try await CLIScanFolders.$configuredFolders.withValue([folder.path]) {
            let choice = try CLIFileSelection(file)
            try await store.associate(choice, with: .obg, scanner: scanner)
            let first = try #require(await store.history(for: .local).items.first)
            #expect(first.association == .obg && !first.associationPaused)
            for (revision, bytes) in [(UInt32(5), incoming), (6, outgoing)] {
                let switching = FxScanner(home: home, checkSignature: { _ in
                    do { try cache.install(bytes) } catch { Issue.record(error) }
                    return .invalid
                }, readVersion: { _ in Issue.record("Selected file ran"); return nil })
                await #expect(throws: CLIAssociationError.changed) {
                    try await store.associate(choice, with: .amp, scanner: switching)
                }
                #expect(try cache.current().revision == revision)
                let saved = try #require(await store.history(for: .local).items.first)
                #expect(saved.id == first.id && saved.associationID == first.associationID)
                #expect(saved.association == .obg && !saved.associationPaused)
            }
            try await store.associate(choice, with: .amp, scanner: scanner)
            let fresh = try #require(await store.history(for: .local).items.first)
            #expect(fresh.id == first.id && fresh.association == .amp && fresh.associationID != first.associationID)
            #expect(try Data(contentsOf: file) == binary && LocalCLIFile(file.path) == stamp)
        }
    }

    @Test func standaloneCatalogMatchSurvivesAnotherScanWithoutAFolderGrant() async throws {
        let file = try make("single-file", binary)
        let known = artifact()
        try release.cache.install(release.signed(5, [known] + release.records))
        let provider = FxProvider(userPaths: [file.path])
        func refresh() async -> CLIHistory {
            _ = await CLIScanFolders.$configuredFolders.withValue([]) {
                await provider.observe(scanner: scanner, store: store)
            }
            return await store.history(for: .local)
        }
        let first = try #require(await refresh().items.first)
        #expect(first.confirmed && first.product == known.product && first.version == known.version)
        let next = try #require(await refresh().items.first)
        #expect(next.confirmed && next.id == first.id && next.version == known.version)
        #expect(next.change != .unavailable && next.missingSince == nil)
    }

    @Test func exactWinsWithoutAddingProviderRowsAndRevokesWhileOffline() async throws {
        let file = try make("private-mac", binary)
        let before = LocalCLIFile(file.path)
        let initial = await observe()
        #expect(initial.items.isEmpty)
        try await CLIScanFolders.$configuredFolders.withValue([folder.path]) {
            try await store.associate(CLIFileSelection(file), with: .obg, scanner: scanner)
        }
        let choice = await observe()
        #expect(choice.items.first?.association == .obg)
        let known = artifact()
        try release.cache.install(release.signed(5, [known] + release.records))
        let current = await observe()
        let confirmed = current.items.first(where: \.confirmed)
        let exact = try #require(confirmed)
        #expect(exact.product == .codex && exact.version == known.version && current.associationCount == 0)
        await #expect(throws: CLIAssociationError.alreadyIdentified) {
            try await CLIScanFolders.$configuredFolders.withValue([folder.path]) {
                try await store.associate(CLIFileSelection(file), with: .obg, scanner: scanner)
            }
        }
        _ = await observe()
        try release.cache.install(release.signed(6, revoked: [known.sha256]))
        let saved = try #require(await store.history(for: .local).items.first { $0.id == exact.id })
        #expect(!saved.confirmed && saved.version == nil && saved.issue == .untrusted)
        let checked = await observe()
        #expect(checked.items.allSatisfy { !$0.confirmed && $0.missingSince == nil })
        let unchanged = try #require(checked.items.first { $0.id == exact.id })
        #expect(!unchanged.confirmed && unchanged.missingSince == nil && unchanged.version == nil)
        #expect(unchanged.issue == .untrusted && unchanged.change != .content)
        let again = try #require(await observe().items.first { $0.id == exact.id })
        #expect(again.issue == .untrusted && again.change != .content)
        #expect(try Data(contentsOf: file) == binary && LocalCLIFile(file.path) == before)
        let edit = try FileHandle(forWritingTo: file)
        try edit.write(contentsOf: Data([0]))
        try edit.close()
        #expect(try Data(contentsOf: file) != binary)
        let edited = try #require(await observe().items.first { $0.id == exact.id })
        #expect(edited.change == .content && edited.issue == nil && !edited.confirmed)
    }

    @Test func wrongArchitectureAndSameLengthScriptAreNotHashCandidates() throws {
        let script = Data("#!/bin/sh\n".utf8) + Data(repeating: 0, count: 1014)
        let shell = try make("private-script", script)
        let app = try make("private-binary", binary)
        let inventory = try MacCLISelection(folders: [folder.path], files: []).snapshot()
        let record = artifact("x86_64")
        let index = MacReleaseIndex(.init(revision: 5, records: [record], revoked: [], latest: nil))
        var remaining: Int64 = 4096
        for path in [shell, app] {
            let file = try #require(inventory.resolve(path.path))
            let result = try file.content(salt: "scope", remaining: &remaining, targeted: false, index: index)
            #expect(result == nil && remaining == 4096)
        }
        let valid = MacReleaseIndex(.init(revision: 5, records: [artifact()], revoked: [], latest: nil))
        let file = try #require(inventory.resolve(app.path))
        let proof = try file.content(salt: "scope", remaining: &remaining, targeted: false, index: valid)
        #expect(proof?.artifact == artifact() && remaining == 3072)
    }

    @Test func contradictoryNativeAndExactIdentitiesDoNotConfirm() async throws {
        _ = try make("private-conflict", binary)
        var probe = FxScanner(home: home, checkSignature: { _ in .vercel }, readVersion: { _ in
            Issue.record("Passive match ran a file")
            return nil
        })
        probe.checkIdentifier = { _ in true }
        try release.cache.install(release.signed(5, [artifact()] + release.records))
        let conflict = try #require(await observe(probe).items.first)
        #expect(conflict.issue == .conflict && !conflict.confirmed && conflict.version == nil)
    }

    @Test func conflictingCatalogBlocksProviderCheckAndReread() async throws {
        let file = try make("fx", binary)
        var probe = FxScanner(home: home, checkSignature: { _ in .vercel }, readVersion: { _ in
            Issue.record("Conflicting file was run")
            return nil
        })
        probe.catalog = release.cache
        let original = try #require(probe.locate(userPaths: [file.path]).installs.first)
        try release.cache.install(release.signed(5, [artifact()] + release.records))
        let installed = try #require(await probe.scan(userPaths: [file.path]).first)
        #expect(installed.problem == .identityConflict && installed.identification == .conflict)
        #expect(await probe.reread(original) == nil)
        let check = FxCheck(latest: { _ in
            Issue.record("A conflict triggered a release lookup")
            return .stable(version: "2.0.0")
        })
        let report = await check.status(of: installed, settings: FxSettings(), busy: nil)
        #expect(report.oneClick == nil && report.manualCommand == nil && report.latestVersion == nil)
    }

    @Test func catalogChangedWhileCheckingChannelWithholdsBothCommands() async throws {
        let file = try make("fx", binary)
        let second = try make("another", binary)
        let cache = release.cache
        let provider = FxProvider(userPaths: [file.path, second.path])
        let probe = FxScanner(home: home, checkSignature: { _ in .vercel }, readVersion: { _ in "0.0.1" })
        for (revision, automatic) in [(UInt32(5), true), (7, false)] {
            let update = try release.signed(revision, [artifact()] + release.records)
            let channel = FxCheck(latest: { _ in
                #expect(try cache.current().revision != revision)
                try cache.install(update)
                return .stable(version: "2.0.0")
            })
            let report = await CLIScanFolders.$configuredFolders.withValue([folder.path]) {
                await provider.check(scanner: probe, store: store, check: channel) {
                    (.init(channel: .stable, autoUpgrade: automatic), [])
                }
            }
            #expect(try cache.current().revision == revision)
            #expect(report.statuses.count == 2 && report.sightings.count == 2)
            for result in report.statuses {
                #expect(result.oneClick == nil && result.manualCommand == nil && result.latestVersion == nil)
                #expect(result.installedVersion == nil && result.withheld == .unsupportedInstaller)
            }
            #expect(report.sightings.allSatisfy { $0.version == nil })
            let history = await store.history(for: .local)
            #expect(history.items.count == 2 && history.lastScan == .complete)
            #expect(history.items.allSatisfy { !$0.confirmed && $0.issue == .conflict && $0.version == nil })
            try cache.install(release.signed(revision + 1))
        }
    }

    @Test func resetDuringChannelLookupStillWins() async throws {
        let file = try make("fx", binary)
        let provider = FxProvider(userPaths: [file.path])
        let probe = FxScanner(home: home, checkSignature: { _ in .vercel }, readVersion: { _ in "0.0.1" })
        let history = store
        let channel = FxCheck(latest: { _ in
            try await history.reset(.local)
            return .stable(version: "2.0.0")
        })
        let report = await CLIScanFolders.$configuredFolders.withValue([folder.path]) {
            await provider.check(scanner: probe, store: history, check: channel) { (.init(), []) }
        }
        #expect(report.statuses.first?.latestVersion == "2.0.0")
        #expect(await history.history(for: .local).items.isEmpty)
    }

    @Test func supersededCatalogCannotCommitSignatureHistory() async throws {
        let file = try make("fx", binary)
        let selection = MacCLISelection(folders: [folder.path], files: [])
        let history = store
        try await CLIScanFolders.$configuredFolders.withValue([folder.path]) {
            let ticket = try await history.begin(.local)
            let context = try await history.prepare(ticket, scope: selection.scope)
            let old = try release.cache.current()
            let installed = FxInstall(path: file.path, executable: file.path, version: "0.0.1", signature: .vercel)
            let batch = try selection.snapshot().observations(installs: [installed], context: context, catalog: old)
            #expect(batch.entities.count == 1)
            try release.cache.install(release.signed(5, [artifact()] + release.records))
            await #expect(throws: LocalIdentityStore.Failure.stale) {
                try await history.commit(context, batch: batch, catalogView: old)
            }
            await history.finish(ticket)
            let result = await history.history(for: .local)
            #expect(result.items.isEmpty && result.lastScan == .failed)
        }
    }

    private actor Reads {
        var paths: [URL] = []
        func record(_ url: URL) { paths.append(url) }
    }

    @Test(arguments: [true, false], [true, false])
    func catalogCannotAuthorizeLaterCopies(blocked: Bool, replaced: Bool) async throws {
        let first = try make("first", binary + Data([1]))
        let second = try make("second", binary)
        let initial = try #require(LocalCLIFile(second.path))
        let cache = release.cache
        let match = artifact()
        try cache.install(release.signed(5, blocked ? [match] + release.records : release.records))
        let clean = try release.signed(6, revoked: blocked ? [match.sha256] : [])
        let reads = Reads()
        var probe = FxScanner(home: home, checkSignature: { _ in .vercel }, readVersion: { file in
            await reads.record(file)
            if file == first {
                do {
                    if replaced {
                        try Data("replacement".utf8).write(to: second, options: .atomic)
                        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: second.path)
                    }
                    try cache.install(clean)
                } catch { Issue.record(error) }
            }
            return "0.0.1"
        }, isQuarantined: { $0 == second && LocalCLIFile($0.path) != initial })
        probe.catalog = cache
        await CLIScanFolders.$configuredFolders.withValue([]) {
            let found = await probe.scan(userPaths: [first.path, second.path])
            #expect(found.count == 2 && found.first?.version == "0.0.1")
            #expect(await reads.paths == (blocked || replaced ? [first] : [first, second]))
            if blocked || replaced {
                #expect(found.last?.problem == .identityUnavailable && found.last?.version == nil)
            } else {
                #expect(found.last?.problem == nil && found.last?.version == "0.0.1")
            }

            let fresh = await probe.scan(userPaths: [second.path])
            #expect(fresh.first?.quarantined == replaced)
            #expect(fresh.first?.version == (replaced ? nil : "0.0.1"))
        }
        #expect(try cache.current().revision == 6)
        #expect((LocalCLIFile(second.path) != initial) == replaced)
    }

    @Test func unchangedSignatureCanEnterAndLeaveConflictWithoutAFileEdit() async throws {
        let file = try make("renamed", binary)
        let stamp = LocalCLIFile(file.path)
        var probe = FxScanner(home: home, checkSignature: { _ in .vercel }, readVersion: { _ in
            Issue.record("Ran an inventory-only copy")
            return nil
        })
        probe.checkIdentifier = { _ in true }
        let initial = try #require(await observe(probe).items.first)
        #expect(initial.confirmed && initial.product == .fx && initial.issue == nil)
        try release.cache.install(release.signed(5, [artifact()] + release.records))
        let conflict = try #require(await observe(probe).items.first)
        #expect(conflict.id == initial.id && conflict.issue == .conflict && !conflict.confirmed)
        #expect(conflict.change != .content)
        try release.cache.install(release.signed(6, revoked: [artifact().sha256]))
        let restored = try #require(await observe(probe).items.first)
        #expect(restored.id == initial.id && restored.confirmed && restored.issue == nil)
        #expect(restored.change != .content && stamp == LocalCLIFile(file.path))

        let edit = try FileHandle(forWritingTo: file)
        try edit.write(contentsOf: Data([0]))
        try edit.close()
        let changed = try #require(await observe(probe).items.first)
        #expect(changed.id == initial.id && changed.change == .content)
    }

    @Test func exhaustionAndUnreadableCatalogWithholdTheCopyWithoutClaimingConflict() async throws {
        let first = try make("first", binary)
        let next = try make("another", binary)
        let cache = release.cache
        try cache.install(release.signed(5, [artifact()] + release.records))
        let rows = [first, next].map {
            FxInstall(path: $0.path, executable: $0.path, version: "0.0.1", signature: .vercel)
        }
        let scan = FxScan(rows, catalog: cache, limit: Int64(binary.count))
        #expect(scan.installs.map(\.problem) == [.identityConflict, .identityUnavailable])
        let report = await FxProvider.report(scan: scan, settings: .init(), processes: [],
            check: FxCheck(latest: { _ in
                Issue.record("Unverified file reached the channel check")
                return .stable(version: "2.0.0")
            }))
        #expect(report.statuses.allSatisfy { $0.installedVersion == nil && $0.latestVersion == nil
            && $0.manualCommand == nil && $0.oneClick == nil })
        #expect(scan.installs.last?.identification == nil)
        try Data("{}".utf8).write(to: cache.directory.appending(path: "state.json"))
        var probe = FxScanner(home: home, checkSignature: { _ in .vercel }, readVersion: { _ in
            Issue.record("Unreadable catalog permitted execution")
            return "1.0.0"
        })
        probe.catalog = cache
        let found = await CLIScanFolders.$configuredFolders.withValue([]) {
            await probe.scan(userPaths: [first.path])
        }
        #expect(found.map(\.problem) == [.identityUnavailable])
        #expect(await probe.reread(rows[0]) == nil)
    }

    @Test func catalogChangedWhileReadingVersion() async throws {
        let file = try make("fx", binary)
        let cache = release.cache
        let update = try release.signed(5, [artifact()] + release.records)
        let provider = FxProvider(userPaths: [file.path])
        var probe = FxScanner(home: home, checkSignature: { _ in .vercel }, readVersion: { _ in
            _ = try? cache.install(update)
            return "0.0.1"
        })
        probe.catalog = cache
        let original = try #require(probe.locate(userPaths: [file.path]).installs.first)
        let found = await CLIScanFolders.$configuredFolders.withValue([folder.path]) {
            await provider.observe(scanner: probe, store: store)
        }
        #expect(try cache.current().revision == 5)
        let history = await store.history(for: .local)
        #expect(history.items.first?.issue == .conflict)
        let row = try #require(found.first)
        #expect(row.problem == .identityConflict && row.version == nil)
        let report = await FxCheck(latest: { _ in .stable(version: "2.0.0") })
            .status(of: row, settings: .init(), busy: nil)
        #expect(report.latestVersion == nil && report.oneClick == nil && report.manualCommand == nil)

        let newer = try release.signed(7, [artifact()] + release.records)
        try cache.install(release.signed(6))
        var check = FxScanner(home: home, checkSignature: { _ in .vercel }, readVersion: { _ in
            _ = try? cache.install(newer)
            return "0.0.1"
        })
        check.catalog = cache
        let reread = await check.reread(original)
        #expect(try cache.current().revision == 7)
        #expect(reread == nil)
    }

    @Test func renamedSignatureGetsTheSameConflictAsTheProviderPath() async throws {
        _ = try make("renamed", binary)
        try release.cache.install(release.signed(5, [artifact()] + release.records))
        var probe = FxScanner(home: home, checkSignature: { _ in .vercel }, readVersion: { _ in
            Issue.record("Ran an inventory-only copy")
            return nil
        })
        probe.checkIdentifier = { _ in true }
        probe.catalog = release.cache
        let found = await CLIScanFolders.$configuredFolders.withValue([folder.path]) {
            await probe.scan()
        }
        let install = try #require(found.first)
        #expect(install.origin == .identified && install.problem == .identityConflict)
        #expect(install.identification == .conflict && install.version == nil)
    }

    @Test func hardLinksShareOneConflictCheck() throws {
        let bytes = binary + Data(repeating: 0, count: (8 << 20) - binary.count)
        let file = try make("fx", bytes)
        try release.cache.install(release.signed(5, [artifact(bytes: bytes)] + release.records))
        var probe = FxScanner(home: home, checkSignature: { _ in .vercel })
        probe.catalog = release.cache
        var paths = [file.path]
        // Reading each name independently would exceed the two GiB allowance.
        for n in 1...256 {
            let link = folder.appending(path: "link-\(n)")
            try FileManager.default.linkItem(at: file, to: link)
            paths.append(link.path)
        }
        let result = CLIScanFolders.$configuredFolders.withValue([]) { probe.locate(userPaths: paths).installs }
        #expect(result.count == 257)
        #expect(result.filter { $0.problem == .identityConflict }.count == 257)
    }
}
