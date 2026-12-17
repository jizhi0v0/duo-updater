import Darwin
import Foundation

/// Give each SSH invocation a private snapshot of an authenticated local index.
struct FingerprintPreview {
    private struct State: Decodable {
        let revision: UInt32
        let pin: String
        let current: String
        let previous: String
        let bootstraps: [FingerprintRepository.Bootstrap]?
    }

    let slot: LinuxFingerprintInventory.IndexState
    let revision: UInt32
    let digest: String
    let input: FileHandle

    func releases() throws -> [String: LinuxReleaseFingerprint] {
        guard let data = try input.readToEnd() else { throw RemoteLinuxError.invalidManifest }
        try input.seek(toOffset: 0)
        let index = try FingerprintTrust.Index.checked(data, revision: revision)
        return Dictionary(uniqueKeysWithValues: index.entries.map { ($0.sha256, $0.release) })
    }

    func verify(_ snapshot: LinuxPackageSnapshot, releases: [String: LinuxReleaseFingerprint]) throws {
        guard snapshot.fingerprints?.indexRevision == Int(revision),
              snapshot.fingerprints?.indexState == slot else { throw RemoteLinuxError.invalidResponse }
        for row in snapshot.packages {
            guard let match = row.fingerprint, releases[match.sha256] == match else {
                throw RemoteLinuxError.invalidResponse
            }
        }
    }

    static func load(_ directory: String, bootstrap: FingerprintRepository.Bootstrap) throws -> Self {
        try load(FingerprintFiles(directory), bootstrap: bootstrap)
    }

    static func load(_ files: FingerprintFiles, bootstrap: FingerprintRepository.Bootstrap) throws -> Self {
        guard let raw = try files.read("state.json", limit: 512 << 10) else { throw RemoteLinuxError.invalidManifest }
        let state = try JSONDecoder().decode(State.self, from: raw)
        guard state.revision >= 2 else { throw RemoteLinuxError.invalidManifest }
        let anchors = try bootstrap.validated(state.bootstraps, revision: state.revision,
                                              pin: state.pin, current: state.current)
        for (slot, digest) in [(LinuxFingerprintInventory.IndexState.current, state.current),
                               (.previous, state.previous)] {
            guard let data = files.index(digest) else { continue }
            let revision = slot == .current ? state.revision : state.revision - 1
            let index = try FingerprintTrust.Index.checked(data, revision: revision)
            for anchor in anchors { try anchor.checkPrefix(index) }
            return try snapshot(data, slot: slot, revision: revision, digest: digest)
        }
        throw RemoteLinuxError.invalidManifest
    }

    /// The build pins these exact bytes independently of any mirror or cache.
    static func bundled(_ url: URL, bootstrap: FingerprintRepository.Bootstrap) throws -> Self {
        let fd = open(url.path, O_RDONLY | O_CLOEXEC | O_NONBLOCK | O_NOFOLLOW)
        guard fd >= 0 else { throw RemoteLinuxError.invalidManifest }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? file.close() }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
              info.st_size > 0, info.st_size <= FingerprintTrust.indexLimit,
              let data = try file.read(upToCount: FingerprintTrust.indexLimit + 1), data.count == info.st_size,
              FingerprintTrust.hash(data) == bootstrap.current else { throw RemoteLinuxError.invalidManifest }
        let index = try FingerprintTrust.Index.checked(data, revision: bootstrap.revision)
        try bootstrap.checkPrefix(index)
        return try snapshot(data, slot: .current, revision: bootstrap.revision, digest: bootstrap.current)
    }

    private static func snapshot(_ data: Data, slot: LinuxFingerprintInventory.IndexState,
                                 revision: UInt32, digest: String) throws -> Self {
        // An anonymous copy binds SSH input to the bytes checked above.
        guard let file = tmpfile() else { throw RemoteLinuxError.invalidManifest }
        defer { fclose(file) }
        let copy = dup(fileno(file))
        guard copy >= 0 else { throw RemoteLinuxError.invalidManifest }
        let input = FileHandle(fileDescriptor: copy, closeOnDealloc: true)
        try input.write(contentsOf: data)
        try input.seek(toOffset: 0)
        return Self(slot: slot, revision: revision,
                    digest: digest, input: input)
    }
}
