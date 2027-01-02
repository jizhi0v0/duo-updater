import Foundation
import Testing
@testable import DuoUpdaterCore

@Suite struct CLIAssociationTests {
    let home = DuoStateDirectory.testProcessScratchRoot.resolvingSymlinksInPath()
        .appending(path: UUID().uuidString, directoryHint: .isDirectory)
    var bin: URL { home.appending(path: "bin", directoryHint: .isDirectory) }
    var store: LocalIdentityStore { .init(directory: home.appending(path: "store")) }
    var probe: FxScanner {
        FxScanner(home: home, checkSignature: { _ in .invalid }, readVersion: { _ in
            Issue.record("A selected file was executed")
            return nil
        })
    }
    let source = Data("#!/bin/sh\nexit 99\n".utf8)
    let fm = FileManager.default

    func file(_ name: String, root: URL? = nil) throws -> URL {
        let path = (root ?? bin).appending(path: name)
        try fm.createDirectory(at: path.deletingLastPathComponent(), withIntermediateDirectories: true)
        try source.write(to: path)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: path.path)
        return path
    }

    func bind(_ path: URL, product: CLIProduct = .obg, scanner: FxScanner? = nil) async throws {
        try await CLIScanFolders.$configuredFolders.withValue([bin.path]) {
            try await store.associate(CLIFileSelection(path), with: product, scanner: scanner ?? probe)
        }
    }

    func check(_ folders: [String]? = nil) async -> CLIHistory {
        let installs = await CLIScanFolders.$configuredFolders.withValue(folders ?? [bin.path]) {
            await FxProvider().observe(scanner: probe, store: store)
        }
        #expect(installs.isEmpty)
        return await store.history(for: .local)
    }

    @Test(arguments: [false, true])
    func restoredReadPermissionKeepsTheChoicePaused(edited: Bool) async throws {
        let path = try file("script")
        try await bind(path)
        let first = try #require(await check().items.first)
        try fm.setAttributes([.posixPermissions: 0o111], ofItemAtPath: path.path)
        let unavailable = try #require(await check().items.first)
        #expect(unavailable.change == .unavailable && unavailable.associationPaused)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: path.path)
        if edited {
            let output = try FileHandle(forWritingTo: path)
            try output.seekToEnd()
            try output.write(contentsOf: Data("# edit\n".utf8))
            try output.close()
        }
        let restored = try #require(await check().items.first)
        #expect(restored.id == first.id && restored.associationID == first.associationID && restored.associationPaused)
        #expect(restored.change == (edited ? .content : nil))
    }

    @Test func followsOnlyTheSameObjectAndContents() async throws {
        let initial = try file("private-binding-script")
        try bindAndCheckFile(initial)
        try await bind(initial)
        let first = try #require(await check().items.first)
        #expect(first.association == .obg && first.version == nil && !first.confirmed && !first.associationPaused)
        let moved = bin.appending(path: "new-script")
        try fm.moveItem(at: initial, to: moved)
        let renamed = try #require(await check().items.first)
        #expect(renamed.id == first.id && renamed.change == .renamed && !renamed.associationPaused)
        try fm.copyItem(at: moved, to: initial)
        let hard = bin.appending(path: "hard")
        try fm.linkItem(at: moved, to: hard)
        try fm.createSymbolicLink(atPath: bin.appending(path: "launcher").path, withDestinationPath: "new-script")
        let linked = await check()
        #expect(linked.items.count == 1 && linked.items.first?.id == first.id && linked.items.first?.entries == 3)
        #expect(linked.items.first?.hardLinks == 1 && linked.items.first?.launchers == 1)
        try (source + Data("# edit".utf8)).write(to: moved)
        let changed = try #require(await check().items.first)
        #expect(changed.associationPaused && changed.change == .content)
        try source.write(to: moved)
        #expect(await check().items.first?.associationPaused == true)
        try await bind(moved, product: .codex)
        let replaced = try #require(await check().items.first)
        #expect(replaced.id == first.id && replaced.association == .codex && !replaced.associationPaused)
        let staleID = try #require(first.associationID)
        await #expect(throws: LocalIdentityStore.Failure.self) {
            try await store.removeAssociation(.local, id: staleID)
        }
        try await store.removeAssociation(.local, id: #require(replaced.associationID))
        let final = await check()
        #expect(final.items.isEmpty && final.associationCount == 0)
        try bindAndCheckFile(initial)
        #expect(try Data(contentsOf: moved) == source)
    }

    private func bindAndCheckFile(_ path: URL) throws {
        #expect(try Data(contentsOf: path) == source)
        #expect(try fm.attributesOfItem(atPath: path.path)[.posixPermissions] as? Int == 0o755)
    }

    @Test func unstableChoicesAndTrustedProductsAreRejected() async throws {
        let outside = try file("outside", root: home)
        let nested = try file("child/tool")
        for invalid in [outside, nested] {
            await #expect(throws: CLIAssociationError.self) { try await bind(invalid) }
        }
        let inside = try file("ordinary")
        try fm.createSymbolicLink(at: bin.appending(path: "escape"), withDestinationURL: outside)
        #expect(throws: CLIAssociationError.self) { try CLIFileSelection(bin.appending(path: "escape")) }
        let picked = try CLIFileSelection(inside)
        try source.write(to: inside, options: .atomic)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: inside.path)
        await #expect(throws: CLIAssociationError.self) {
            try await CLIScanFolders.$configuredFolders.withValue([bin.path]) {
                try await store.associate(picked, with: .fx, scanner: probe)
            }
        }
        let recognized = FxScanner(home: home, checkSignature: { _ in .vercel })
        await #expect(throws: CLIAssociationError.self) { try await bind(inside, scanner: recognized) }
        #expect(await check().items.isEmpty)
    }

    @Test func providerLookupDoesNotGrantManualAssociation() async throws {
        let expected = probe.conventionalPath
        let parent = expected.deletingLastPathComponent()
        let tool = try file(expected.lastPathComponent, root: parent)
        await #expect(throws: CLIAssociationError.unavailable) { try await bind(tool) }
        #expect(await store.history(for: .local).associationCount == 0)
        try await CLIScanFolders.$configuredFolders.withValue([parent.path]) {
            try await store.associate(CLIFileSelection(tool), with: .obg, scanner: probe)
        }
        let authorized = await store.history(for: .local)
        #expect(authorized.associationCount == 1 && authorized.items.first?.association == .obg)
        try bindAndCheckFile(tool)
    }

    @Test func aProviderOnlyNameCannotKeepAnAssociationAlive() async throws {
        let path = try file("script")
        let provider = probe.conventionalPath
        try fm.createDirectory(at: provider.deletingLastPathComponent(), withIntermediateDirectories: true)
        try await bind(path)
        let bound = try #require(await check().items.first)
        func refresh() async -> CLIHistory {
            _ = await CLIScanFolders.$configuredFolders.withValue([bin.path]) {
                await FxProvider().observe(scanner: probe, store: store)
            }
            return await store.history(for: .local)
        }
        try fm.linkItem(at: path, to: provider)
        let linked = try #require(await refresh().items.first)
        #expect(linked.id == bound.id && !linked.associationPaused)
        try fm.removeItem(at: path)
        let outside = try #require(await refresh().items.first)
        #expect(outside.id == bound.id && outside.associationPaused && outside.missingSince == nil)
        try fm.moveItem(at: provider, to: path)
        #expect(await check().items.first?.associationPaused == true)
        try bindAndCheckFile(path)
    }

    @Test func anIdentifierIsNotAnAuthenticatedSignature() async throws {
        let path = try file("custom")
        var scanner = FxScanner(home: home, checkSignature: { _ in .otherSigner })
        scanner.checkIdentifier = { _ in true }
        try await bind(path, scanner: scanner)
        let choice = try #require(await check().items.first)
        #expect(choice.association == .obg && choice.version == nil && !choice.confirmed)
    }

    @Test func unreadableReselectionPausesOnlyThatChoice() async throws {
        let path = try file("first")
        try await bind(path)
        try await bind(file("second"), product: .fx)
        let previous = await check()
        let first = try #require(previous.items.first { $0.association == .obg })
        let other = try #require(previous.items.first { $0.association == .fx })
        try fm.setAttributes([.posixPermissions: 0o111], ofItemAtPath: path.path)
        await #expect(throws: CLIAssociationError.self) { try await bind(path, product: .codex) }
        let after = await store.history(for: .local)
        #expect(after.lastScan == .complete && after.lastSuccess == previous.lastSuccess)
        #expect(after.items.first { $0.id == first.id }?.associationPaused == true)
        #expect(after.items.first { $0.id == other.id }?.associationPaused == false)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: path.path)
        #expect(await check().items.first { $0.id == first.id }?.associationPaused == true)
        try await bind(path, product: .codex)
        let again = try #require(await check().items.first { $0.id == first.id })
        #expect(again.association == .codex && !again.associationPaused)
    }

    @Test func rejectedSelectionsPreserveAnUnrelatedVerifiedScan() async throws {
        let known = try file("signed-product")
        let outside = try file("outside", root: home)
        var probe = FxScanner(home: home, checkSignature: { _ in .vercel }, readVersion: { _ in
            Issue.record("Unexpected execution")
            return nil
        }, isQuarantined: { _ in true })
        probe.checkIdentifier = { _ in true }
        let scanner = probe
        _ = await CLIScanFolders.$configuredFolders.withValue([bin.path]) {
            await FxProvider().observe(scanner: scanner, store: store)
        }
        let before = await store.history(for: .local)
        let id = try #require(before.items.first?.id)
        #expect(before.items.first?.confirmed == true && before.lastScan == .complete)
        for rejected in [outside, known] {
            await #expect(throws: CLIAssociationError.self) { try await bind(rejected, scanner: scanner) }
            let after = await store.history(for: .local)
            #expect(after.lastScan == before.lastScan && after.lastSuccess == before.lastSuccess)
            #expect(after.items.first?.id == id && after.items.first?.confirmed == true && after.associationCount == 0)
        }
    }

    @Test func replacementWithdrawalAndReinstallDoNotCarryIntent() async throws {
        let path = try file("tool")
        try await bind(path)
        let previous = try #require(await check().items.first)
        try source.write(to: path, options: .atomic)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: path.path)
        let removed = await check()
        #expect(removed.items.count == 1 && removed.items.first?.life == .missing
                && removed.items.first?.associationPaused == true)
        try await bind(path)
        let current = try #require(await check().items.first)
        #expect(current.id != previous.id && !current.associationPaused)
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: path.path)
        let blocked = await check()
        #expect(blocked.items.first?.associationPaused == true && blocked.items.first?.change == .unavailable)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: path.path)
        try await bind(path)
        let withdrawn = await check([])
        #expect(withdrawn.items.isEmpty && withdrawn.associationCount == 2)
        #expect(await check().items.isEmpty)
        try await store.removeAllAssociations(.local)
        #expect(await check().associationCount == 0)
    }

    @Test func reassociationRetainsAnUnresolvedLauncherUntilRechecked() async throws {
        let previous = try file("first")
        let launcher = bin.appending(path: "launch")
        try fm.createSymbolicLink(atPath: launcher.path, withDestinationPath: "first")
        try await bind(previous)
        let before = try #require(await check().items.first)
        #expect(before.launchers == 1)

        let next = bin.appending(path: "second")
        try fm.moveItem(at: previous, to: next)
        try await bind(next, product: .codex)
        let updated = try #require(await store.history(for: .local).items.first)
        #expect(updated.id == before.id && updated.association == .codex && updated.launchers == 0)
        try fm.removeItem(at: next)
        let blocked = await check()
        #expect(blocked.lastScan == .partial && blocked.items.first?.life == .observed)
        #expect(blocked.items.first?.missingSince == nil)

        try fm.removeItem(at: launcher)
        let missing = await check()
        #expect(missing.lastScan == .complete && missing.items.first?.life == .missing)
        #expect(missing.items.first?.associationPaused == true)
    }

    @Test func withdrawalOnlyAffectsTheChosenAssociation() async throws {
        try await bind(file("first"))
        try await bind(file("second"), product: .fx)
        let both = await check()
        #expect(both.associationCount == 2)
        let first = try #require(both.items.first { $0.association == .obg }?.associationID)
        let second = try #require(both.items.first { $0.association == .fx }?.associationID)
        try await store.removeAssociation(.local, id: first)
        let remaining = await check()
        #expect(remaining.associationCount == 1 && remaining.items.first?.associationID == second)
        #expect(remaining.items.first?.confirmed == false)
    }
}
