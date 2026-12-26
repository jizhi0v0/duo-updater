import Darwin
import Foundation
import os

/// One private document per saved device. The lock also serializes the app and
/// the Mac CLI. Atomic replacement publishes the scan status and history together.
public struct LocalIdentityStore: Sendable {
    public static let shared = Self()
    public static let didChange = Notification.Name("DuoCLIHistoryDidChange")
    let directory: URL

    init(directory: URL? = nil) {
        let base = DuoStateDirectory.isTestProcess ? DuoStateDirectory.testProcessScratchRoot : DuoStateDirectory.base
        self.directory = directory ?? base.appending(path: "com.duoupdater.app/CLIIdentity", directoryHint: .isDirectory)
    }

    enum Failure: Error { case readOnly, stale, unavailable }

    private struct Document: Codable {
        var version = 1
        var pending: String?
        var lastScan: CLIHistory.Scan?
        var current: CLIHistoryGeneration?
        var suspended: [CLIHistoryGeneration] = []

        mutating func activate(_ scope: CLIHistoryScope) {
            if let current, !current.active.isEmpty || !current.closed.isEmpty {
                suspended.append(current)
            }
            current = CLIHistoryGeneration(scope: scope)
            lastScan = nil
        }

        mutating func prune(at now: Date) {
            current?.prune(at: now)
            for index in suspended.indices { suspended[index].prune(at: now) }
            suspended.removeAll { $0.active.isEmpty && $0.closed.isEmpty }
        }

        func migration(_ target: CLIHistoryTarget) -> UUID? {
            guard case .remote = target, pending == nil, let previous = suspended.last, let current,
                  previous.scope.account == current.scope.account, previous.scope != current.scope,
                  !previous.active.isEmpty || !previous.closed.isEmpty else { return nil }
            return current.id
        }

        func history(_ target: CLIHistoryTarget, readOnly: Bool = false) -> CLIHistory {
            let observed = pending == nil && (lastScan == .complete || lastScan == .partial) ? current?.lastScanID : nil
            var items = current?.active.values.map { $0.item(from: observed) } ?? []
            items += current?.closed.map { $0.item(from: nil) } ?? []
            items.sort { $0.lastSeen == $1.lastSeen ? $0.id.uuidString < $1.id.uuidString : $0.lastSeen > $1.lastSeen }
            return .init(items: items, lastScan: lastScan, lastSuccess: current?.lastSuccess,
                         readOnly: readOnly || version != 1, migration: migration(target),
                         pausedCount: suspended.reduce(0) { $0 + $1.active.count + $1.closed.count })
        }
    }

    /// The initiation order wins. A later failure, reset or user decision also
    /// invalidates the earlier scan, even across two independent clients.
    func begin(_ target: CLIHistoryTarget, now: Date = .now) async throws -> CLIHistoryTicket {
        try await access(target) { doc in
            // Retention is independent of scan success. Hosts that remain
            // offline must not keep expired observations indefinitely.
            doc.prune(at: now)
            let ticket = CLIHistoryTicket(target: target, scanID: CLIIdentityToken.random())
            doc.pending = ticket.scanID
            return ticket
        }
    }

    func prepare(_ ticket: CLIHistoryTicket, scope: CLIHistoryScope) async throws -> CLIHistoryContext {
        try await access(ticket.target) { doc in
            guard doc.pending == ticket.scanID else { throw Failure.stale }
            if doc.current?.scope != scope { doc.activate(scope) }
            guard let context = doc.current?.context(ticket) else { throw Failure.unavailable }
            return context
        }
    }

    @discardableResult
    func commit(_ context: CLIHistoryContext, batch: CLIObservationBatch, now: Date = .now) async throws -> [String: UUID] {
        try await access(context.ticket.target) { doc in
            guard doc.pending == context.ticket.scanID, doc.current?.id == context.generation,
                  doc.current?.salt == context.request.scopeSalt else { throw Failure.stale }
            doc.pending = nil
            if let current = doc.current, let root = current.root, root != batch.root {
                // The old salt and targeted tokens describe a different directory.
                // Show positive matches in the live list, start fresh on the next scan.
                doc.activate(current.scope)
                doc.lastScan = .partial
                return [:]
            }
            doc.lastScan = batch.complete ? .complete : .partial
            return doc.current?.apply(batch, request: context.request, at: now) ?? [:]
        }
    }

    func finish(_ ticket: CLIHistoryTicket, legacy: Bool = false) async {
        // Cancellation must retire the reservation too. Re-check its ID
        // under the lock in case a new request has already superseded it.
        await Task {
            try? await access(ticket.target) { doc in
                guard doc.pending == ticket.scanID else { throw Failure.stale }
                doc.pending = nil
                doc.lastScan = legacy ? .legacy : .failed
            }
        }.value
    }

    /// A package-only connection must not keep matching inventory against a
    /// previously authenticated account when an alias changes ownership.
    public func verified(_ security: RemoteLinuxClient.Security, device: UUID) async {
        let scope = CLIHistoryScope.linux(security.peer)
        try? await access(.remote(device)) { doc in
            guard let current = doc.current, current.scope != scope else { throw Failure.stale }
            doc.pending = nil
            doc.activate(scope)
            doc.prune(at: .now)
        }
    }

    public func history(for target: CLIHistoryTarget) async -> CLIHistory {
        do {
            return try await access(target, writing: false) { $0.history(target) }
        } catch {
            return Document().history(target, readOnly: true)
        }
    }

    public func reset(_ target: CLIHistoryTarget) async throws {
        try await access(target) { doc in doc = Document() }
    }

    public func migrate(device: UUID, generation: UUID, verified: RemoteLinuxClient.Security) async throws {
        try await migrate(device: device, generation: generation, peer: verified.peer)
    }

    func migrate(device: UUID, generation: UUID, peer: LinuxSSHIdentity) async throws {
        let target = CLIHistoryTarget.remote(device)
        try await access(target) { doc in
            guard doc.migration(target) == generation, let old = doc.suspended.last, let current = doc.current,
                  current.scope == .linux(peer) else { throw Failure.stale }
            doc.suspended.removeLast()
            // Preserve observations collected after the key rotation. They
            // used a different salt and cannot be merged by token equality.
            doc.activate(current.scope)
            doc.current?.salt = old.salt
            doc.current?.root = old.root
            doc.current?.active = old.active
            doc.current?.closed = old.closed
            doc.current?.lastSuccess = old.lastSuccess
            doc.pending = nil
            doc.lastScan = nil
        }
    }

    private func file(_ target: CLIHistoryTarget) -> URL {
        switch target {
        case .local: directory.appending(path: "mac-\(getuid()).json")
        case .remote(let id): directory.appending(path: "\(id.uuidString).json")
        }
    }

    private func access<T: Sendable>(_ target: CLIHistoryTarget, writing: Bool = true,
                                     _ body: @escaping @Sendable (inout Document) throws -> T) async throws -> T {
        let cancelled = OSAllocatedUnfairLock(initialState: false)
        return try await withTaskCancellationHandler {
            try Task.checkCancellation()
            let result = try await offCooperativePool {
                let url = self.file(target)
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                        attributes: [.posixPermissions: 0o700])
                let lock = open(directory.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
                guard lock >= 0 else { throw Failure.unavailable }
                defer { close(lock) }
                var info = stat()
                guard fstat(lock, &info) == 0, info.st_uid == getuid(), info.st_mode & 0o077 == 0,
                      flock(lock, writing ? LOCK_EX : LOCK_SH) == 0 else { throw Failure.unavailable }
                let fd = open(url.path, O_RDONLY | O_NONBLOCK | O_CLOEXEC | O_NOFOLLOW)
                var doc: Document
                if fd >= 0 {
                    let input = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
                    defer { try? input.close() }
                    guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
                          info.st_uid == getuid(), info.st_mode & 0o077 == 0,
                          info.st_size > 0, info.st_size <= 32 << 20,
                          let data = try input.read(upToCount: Int(info.st_size) + 1), data.count == info.st_size
                    else { throw Failure.readOnly }
                    doc = try JSONDecoder().decode(Document.self, from: data)
                } else {
                    guard errno == ENOENT else { throw Failure.unavailable }
                    doc = Document()
                }
                guard !writing || doc.version == 1 else { throw Failure.readOnly }
                let result = try body(&doc)
                guard writing else { return result }
                let data = try JSONEncoder().encode(doc)
                guard data.count <= 32 << 20 else { throw Failure.unavailable }
                let temporary = directory.appending(path: UUID().uuidString)
                let out = open(temporary.path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
                guard out >= 0 else { throw Failure.unavailable }
                defer { unlink(temporary.path) }
                let output = FileHandle(fileDescriptor: out, closeOnDealloc: true)
                try output.write(contentsOf: data)
                try output.synchronize()
                try output.close()
                try cancelled.withLock {
                    guard !$0 else { throw CancellationError() }
                    guard rename(temporary.path, url.path) == 0 else { throw Failure.unavailable }
                }
                return result
            }
            if writing { NotificationCenter.default.post(name: Self.didChange, object: nil) }
            return result
        } onCancel: {
            cancelled.withLock { $0 = true }
        }
    }
}
