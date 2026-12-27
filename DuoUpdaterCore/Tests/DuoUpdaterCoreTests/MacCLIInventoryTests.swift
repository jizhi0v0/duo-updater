import Foundation
import Testing
@testable import DuoUpdaterCore

@Suite struct MacCLIInventoryTests {
    private let home = DuoStateDirectory.testProcessScratchRoot.resolvingSymlinksInPath()
        .appending(path: UUID().uuidString, directoryHint: .isDirectory)
    private var bin: URL { home.appending(path: "bin", directoryHint: .isDirectory) }
    private var store: LocalIdentityStore { .init(directory: home.appending(path: "state")) }
    private let contents = Data("#!/bin/sh\nexit 97\n".utf8)

    private func sample(_ name: String, in root: URL? = nil) throws -> URL {
        let path = (root ?? bin).appending(path: name)
        try FileManager.default.createDirectory(at: path.deletingLastPathComponent(), withIntermediateDirectories: true)
        try contents.write(to: path)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: path.path)
        return path
    }

    private func scan(folders: [String]? = nil, paths: [String] = []) async -> CLIHistory {
        let bytes = contents
        var probe = FxScanner(home: home, checkSignature: { url in
            (try? Data(contentsOf: url)) == bytes ? .vercel : .invalid
        }, readVersion: { url in
            if url.lastPathComponent != "fx" { Issue.record("Tried to run passive discovery") }
            return "1.0"
        })
        probe.checkIdentifier = { _ in true }
        _ = await CLIScanFolders.$configuredFolders.withValue(folders ?? [bin.path]) {
            await FxProvider(userPaths: paths).observe(scanner: probe, store: store)
        }
        return await store.history(for: .local)
    }

    @Test func renameCopiesAndLaunchersRespectBoundaries() async throws {
        let original = try sample("original")
        let fm = FileManager.default
        let start = await scan()
        let initial = try #require(start.items.first)
        #expect(initial.confirmed && initial.product == .fx && initial.entries == 1)
        let renamed = bin.appending(path: "renamed")
        try fm.moveItem(at: original, to: renamed)
        let moved = await scan()
        #expect(moved.items.first?.id == initial.id && moved.items.first?.change == .renamed)
        let linked = bin.appending(path: "hard")
        try fm.linkItem(at: renamed, to: linked)
        let launch = bin.appending(path: "launch")
        try fm.createSymbolicLink(atPath: launch.path, withDestinationPath: "renamed")
        try fm.createSymbolicLink(atPath: bin.appending(path: "nested-link").path, withDestinationPath: "./launch")
        try fm.createSymbolicLink(atPath: bin.appending(path: "cycle").path, withDestinationPath: "cycle")
        let outside = try sample("outside", in: home)
        try fm.createSymbolicLink(at: bin.appending(path: "out"), withDestinationURL: outside)
        _ = try sample("nested/hidden")
        let many = await scan()
        #expect(many.items.count == 1)
        let active = try #require(many.items.first)
        #expect(active.entries == 4 && active.hardLinks == 1 && active.launchers == 2 && active.id == initial.id)
        let copy = try sample("copy")
        let two = await scan()
        #expect(two.items.count == 2 && Set(two.items.map(\.id)).count == 2)
        try fm.removeItem(at: renamed)
        try fm.removeItem(at: linked)
        let dangling = await scan()
        #expect(dangling.lastScan == .partial && dangling.items.allSatisfy { $0.life == .observed })
        try fm.removeItem(at: launch)
        try fm.removeItem(at: bin.appending(path: "nested-link"))
        let gone = await scan()
        #expect(gone.items.first { $0.id == initial.id }?.life == .missing)
        #expect(try Data(contentsOf: copy) == contents && Data(contentsOf: outside) == contents)
        let paused = await scan(folders: [])
        #expect(paused.items.isEmpty && paused.pausedCount == 2 && paused.migration == nil)
    }

    @Test func changingContentPermissionsAndVolumeRoot() async throws {
        let path = try sample("renamed")
        let fm = FileManager.default
        let start = await scan()
        let id = try #require(start.items.first?.id)
        try fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: path.path)
        let unavailable = await scan()
        #expect(unavailable.items.first?.change == .unavailable && unavailable.items.first?.confirmed == false)
        #expect(unavailable.lastScan == .partial && unavailable.items.first?.missingSince == nil)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: path.path)
        let handle = try FileHandle(forWritingTo: path)
        try handle.write(contentsOf: Data("other".utf8))
        try handle.close()
        let changed = await scan()
        #expect(changed.items.first?.id == id && changed.items.first?.change == .content)
        #expect(changed.items.first?.confirmed == false && changed.items.first?.version == nil)
        try fm.moveItem(at: bin, to: home.appending(path: "withdrawn"))
        try fm.createDirectory(at: bin, withIntermediateDirectories: false)
        let replaced = await scan()
        #expect(replaced.items.isEmpty && replaced.pausedCount == 1 && replaced.lastScan == .partial)
    }

    @Test func explicitFileDoesNotAuthorizeItsSibling() async throws {
        let one = try sample("fx")
        _ = try sample("unselected")
        let observed = await scan(folders: [], paths: [one.path])
        #expect(observed.items.count == 1 && observed.items.first?.version == "1.0")
        let selection = MacCLISelection(folders: [], files: [one.path])
        let list = try selection.snapshot()
        #expect(list.resolve(one.path) != nil && list.resolve(bin.appending(path: "unselected").path) == nil)
        let first = try #require(list.resolve(one.path))
        var budget: Int64 = first.stamp.size - 1
        #expect(throws: MacCLIInventory.Failure.limit) { try first.content(salt: "test", remaining: &budget) }
        let handle = try FileHandle(forWritingTo: one)
        try handle.write(contentsOf: Data("other".utf8))
        try handle.close()
        let changed = await scan(folders: [], paths: [one.path])
        #expect(changed.lastScan == .complete && changed.items.count == 1)
        #expect(changed.items.first?.id == observed.items.first?.id && changed.items.first?.change == .content)
        #expect(changed.items.first?.confirmed == false && changed.items.first?.version == nil)
        try FileManager.default.removeItem(at: one)
        _ = try sample("fx")
        budget = 1024
        #expect(throws: MacCLIInventory.Failure.unstable) { try first.content(salt: "test", remaining: &budget) }
    }
}
