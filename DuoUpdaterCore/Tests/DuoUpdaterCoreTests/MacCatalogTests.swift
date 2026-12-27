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
        #expect(try Data(contentsOf: file) == binary && LocalCLIFile(file.path) == before)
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
        let original = try #require(probe.locate(userPaths: [file.path]).first)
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
}
