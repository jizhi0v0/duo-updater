import Darwin
import Foundation

/// The fixture never executes its two candidates. An unexpected launch would
/// leave the marker in the isolated state directory. The only authorized
/// directory contains these files and their aliases.
public enum AssociationSamples {
    private enum Failure: Error { case unexpected(Int) }
    private static func require(_ value: Bool, _ line: Int = #line) throws {
        guard value else { throw Failure.unexpected(line) }
    }

    public static func verify(root: URL, manifest: LinuxCLIManifest) async throws {
        let home = root.appending(path: "choice")
        let folder = home.appending(path: "bin", directoryHint: .isDirectory)
        let fm = FileManager.default
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let store = LocalIdentityStore(directory: home.appending(path: "state"))
        let scanner = FxScanner(home: home, readVersion: { _ in fatalError("Unexpected command execution") })
        let sentinel = root.appending(path: "unexpected-execution")
        let binary = folder.appending(path: "private-compiled")
        let script = folder.appending(path: "private-script")
        let scriptBytes = Data("#!/bin/sh\ntouch \"$DUO_STATE_DIR/unexpected-execution\"\n".utf8)
        let bytes = try Data(contentsOf: manifest.directory.appending(path: "local-fixture.bin"))
        try require(bytes.prefix(4) == Data([0xcf, 0xfa, 0xed, 0xfe]))
        try bytes.write(to: binary)
        try scriptBytes.write(to: script)
        for path in [binary, script] {
            try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: path.path)
        }
        let roots = [folder.path]
        func assign(_ file: URL, _ product: CLIProduct) async throws {
            let selected = try CLIFileSelection(file)
            try await CLIScanFolders.$configuredFolders.withValue(roots) {
                try await store.associate(selected, with: product, scanner: scanner)
            }
            try require(LocalCLIFile(file.path) == selected.stamp)
        }
        func observe() async throws -> CLIHistory {
            let files = try fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            let stamps = files.map { LocalCLIFile($0.path) }
            let installs = await CLIScanFolders.$configuredFolders.withValue(roots) {
                await FxProvider().observe(scanner: scanner, store: store)
            }
            try require(installs.isEmpty && !fm.fileExists(atPath: sentinel.path))
            try require(stamps == files.map { LocalCLIFile($0.path) })
            return await store.history(for: .local)
        }
        let providerPath = scanner.conventionalPath
        try fm.createDirectory(at: providerPath.deletingLastPathComponent(), withIntermediateDirectories: true)
        try scriptBytes.write(to: providerPath)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: providerPath.path)
        do {
            try await assign(providerPath, .codex)
            throw Failure.unexpected(#line)
        } catch CLIAssociationError.unavailable {}
        try require(await store.history(for: .local).associationCount == 0)
        try require(try Data(contentsOf: providerPath) == scriptBytes && !fm.fileExists(atPath: sentinel.path))
        try fm.removeItem(at: providerPath)
        print("CASE provider-path-needs-folder-grant")

        let initial = try await observe()
        try require(initial.items.isEmpty)
        try await assign(binary, .fx)
        try await assign(script, .codex)
        let selected = try await observe()
        guard let tool = selected.items.first(where: { $0.association == .fx }),
              let text = selected.items.first(where: { $0.association == .codex }) else { throw Failure.unexpected(#line) }
        try require(selected.associationCount == 2 && selected.items.count == 2)
        try require(selected.items.allSatisfy { !$0.associationPaused && !$0.confirmed && $0.version == nil })
        let file = store.directory.appending(path: "mac-\(getuid()).json")
        let saved = String(decoding: try Data(contentsOf: file), as: UTF8.self)
        try require(!saved.contains("private-") && !saved.contains(home.path))
        print("CASE intentional-mac-associations")

        let moved = folder.appending(path: "private-moved")
        try fm.moveItem(at: binary, to: moved)
        try fm.copyItem(at: moved, to: binary)
        let copied = try await observe()
        try require(copied.items.count == 2 && copied.items.first { $0.id == tool.id }?.change == .renamed)
        let stale = try CLIFileSelection(moved)
        try bytes.write(to: moved, options: .atomic)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: moved.path)
        do {
            try await CLIScanFolders.$configuredFolders.withValue(roots) {
                try await store.associate(stale, with: .obg, scanner: scanner)
            }
            throw Failure.unexpected(#line)
        } catch is CLIAssociationError {}
        try (scriptBytes + Data("#edit\n".utf8)).write(to: script)
        let changed = try await observe()
        try require(changed.items.count == 2 && changed.items.allSatisfy(\.associationPaused))
        try require(changed.items.first { $0.id == tool.id }?.life == .missing)
        try require(changed.items.first { $0.id == text.id }?.change == .content)
        try scriptBytes.write(to: script)
        let restored = try await observe()
        try require(restored.items.allSatisfy(\.associationPaused))
        try await assign(moved, .fx)
        let active = try await observe()
        guard let new = active.items.first(where: { !$0.associationPaused }), let id = new.associationID
        else { throw Failure.unexpected(#line) }
        try require(new.id != tool.id && new.version == nil && !new.confirmed)
        try await store.removeAssociation(.local, id: id)
        try require(try await observe().associationCount == 2)
        try await store.removeAllAssociations(.local)
        let clean = try await observe()
        try require(clean.items.isEmpty && clean.associationCount == 0)
        try require(try Data(contentsOf: binary) == bytes && Data(contentsOf: moved) == bytes && Data(contentsOf: script) == scriptBytes)
        print("CASE pause-reselect-and-withdraw")
    }
}
