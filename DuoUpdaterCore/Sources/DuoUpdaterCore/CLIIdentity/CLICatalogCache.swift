import Darwin
import Foundation
import os

/// A recovered snapshot has its own revision and digest. The revocations
/// always come from the latest committed, independently signed receipt.
struct CLICatalogView: Sendable {
    let revision: UInt32
    let records: [CLIArtifact]
    let revoked: Set<String>
    let latest: CLICatalogReceipt?

    static let bundled = Self(revision: BundledFingerprintIndex.revision, records: [], revoked: [], latest: nil)
}

struct CLICatalogCache: Sendable {
    static var shared: Self {
        let root = DuoStateDirectory.isTestProcess ? DuoStateDirectory.testProcessScratchRoot : DuoStateDirectory.base
        return Self(directory: root.appending(path: "com.duoupdater.app/CLIReleaseCatalog", directoryHint: .isDirectory),
                    publicKey: CLICatalogDistribution.publicKey)
    }

    let directory: URL
    let publicKey: Data

    /// Publish the state file last. A crash between renames leaves an
    /// unreferenced body, never a new catalog with an old revocation list.
    private struct State: Codable {
        var version = 1
        let latest: CLICatalogReceipt
        let previous: CLICatalogReceipt?
    }

    private func state(_ fd: Int32) throws -> State? {
        guard let bytes = try read(fd, "state.json", limit: 2 << 20) else { return nil }
        let state = try JSONDecoder().decode(State.self, from: bytes)
        guard state.version == 1, try CLICatalogManifest.encode(state) == bytes else { throw CLICatalogError.unsupported }
        try state.latest.verify(publicKey)
        if let previous = state.previous {
            try previous.verify(publicKey)
            guard state.latest.succeeds(previous) else { throw CLICatalogError.rollback }
        }
        return state
    }

    private func name(_ receipt: CLICatalogReceipt) -> String {
        "catalog-\(receipt.manifest.revision).json"
    }

    private func snapshot(_ fd: Int32, _ receipt: CLICatalogReceipt) -> [CLIArtifact]? {
        guard let bytes = try? read(fd, name(receipt), limit: CLICatalogEnvelope.limit),
              let file = try? CLICatalogEnvelope.verified(bytes, key: publicKey), file.receipt == receipt else { return nil }
        return file.artifacts
    }

    func current() throws -> CLICatalogView {
        try access { fd in
            guard let fd, let state = try state(fd) else { return .bundled }
            return resolve(fd, state)
        }
    }

    private func resolve(_ fd: Int32, _ state: State) -> CLICatalogView {
        let revoked = Set(state.latest.manifest.revoked)
        for receipt in [state.latest, state.previous].compactMap({ $0 }) {
            if let entries = snapshot(fd, receipt) {
                return .init(revision: receipt.manifest.revision,
                             records: entries.filter { !revoked.contains($0.sha256) },
                             revoked: revoked, latest: state.latest)
            }
        }
        return .init(revision: BundledFingerprintIndex.revision, records: [], revoked: revoked, latest: state.latest)
    }

    /// Do not accept an answer to a pre-revocation query after publication.
    func isCurrent(_ view: CLICatalogView) throws -> Bool {
        try access { try matches(view, in: $0) }
    }

    private func matches(_ view: CLICatalogView, in fd: Int32?) throws -> Bool {
        let state = try fd.flatMap { try self.state($0) }
        guard state?.latest == view.latest else { return false }
        // A repair can replace a fallback without advancing the receipt.
        if let fd, let state, state.latest.manifest.revision != view.revision,
           resolve(fd, state).revision != view.revision { return false }
        return true
    }

    /// Hold the shared catalog lock through the final history rename, even
    /// before the first install. Scanning and staging happen outside it.
    func withCurrent(_ view: CLICatalogView, _ publish: () throws -> Void) throws -> Bool {
        try access(.publishHistory) { fd in
            guard let fd, try matches(view, in: fd) else { return false }
            try publish()
            return true
        }
    }

    func revocations() throws -> Set<String> {
        try access { fd in
            guard let fd else { return [] }
            return try Set(state(fd)?.latest.manifest.revoked ?? [])
        }
    }

    @discardableResult
    func install(_ bytes: Data, cancelled: OSAllocatedUnfairLock<Bool> = .init(initialState: false)) throws -> Set<String> {
        let file = try CLICatalogEnvelope.verified(bytes, key: publicKey)
        let next = file.receipt
        try access(.install) { fd in
            guard let fd else { throw CLICatalogError.storage }
            let old = try state(fd)
            var previous: CLICatalogReceipt?
            if let old {
                if old.latest == next {
                    if snapshot(fd, next) == nil { try replace(fd, name(next), bytes, cancelled) }
                    return
                }
                guard next.succeeds(old.latest) else { throw CLICatalogError.rollback }
                previous = snapshot(fd, old.latest) == nil ? old.previous : old.latest
            }
            let commit = try CLICatalogManifest.encode(State(latest: next, previous: previous))
            try replace(fd, name(next), bytes, cancelled)
            try replace(fd, "state.json", commit, cancelled)
            if let old {
                for stale in [old.latest, old.previous].compactMap({ $0 }) where stale != previous {
                    unlinkat(fd, name(stale), 0)
                }
            }
        }
        return Set(next.manifest.revoked)
    }

    private enum Access { case read, publishHistory, install }

    /// Only a read can use the bundled view without a directory. Both writers
    /// need the same lock target before checking the first signed receipt.
    private func access<T>(_ mode: Access = .read, _ body: (Int32?) throws -> T) throws -> T {
        let flags = O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC
        var fd = open(directory.path, flags)
        if fd < 0 && errno == ENOENT {
            if mode == .read { return try body(nil) }
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            fd = open(directory.path, flags)
        }
        guard fd >= 0 else { throw CLICatalogError.storage }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_uid == getuid(), info.st_mode & 0o077 == 0,
              flock(fd, mode == .install ? LOCK_EX : LOCK_SH) == 0 else { throw CLICatalogError.storage }
        return try body(fd)
    }

    private func read(_ directory: Int32, _ file: String, limit: Int) throws -> Data? {
        let fd = openat(directory, file, O_RDONLY | O_CLOEXEC | O_NONBLOCK | O_NOFOLLOW)
        if fd < 0 && errno == ENOENT { return nil }
        guard fd >= 0 else { throw CLICatalogError.storage }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? handle.close() }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
              info.st_size > 0, info.st_size <= limit,
              let data = try handle.read(upToCount: Int(info.st_size) + 1), data.count == info.st_size
        else { throw CLICatalogError.storage }
        return data
    }

    private func replace(_ directory: Int32, _ file: String, _ bytes: Data,
                         _ cancelled: OSAllocatedUnfairLock<Bool>) throws {
        try Task.checkCancellation()
        let temporary = UUID().uuidString
        let fd = openat(directory, temporary, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw CLICatalogError.storage }
        defer { unlinkat(directory, temporary, 0) }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        try handle.write(contentsOf: bytes)
        try handle.synchronize()
        try handle.close()
        try cancelled.withLock {
            guard !$0 else { throw CancellationError() }
            guard renameat(directory, temporary, directory, file) == 0 else { throw CLICatalogError.storage }
        }
    }
}
