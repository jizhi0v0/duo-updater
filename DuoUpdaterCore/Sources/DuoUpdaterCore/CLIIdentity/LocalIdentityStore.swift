import Darwin
import Foundation
import os

extension DuoStateDirectory {
    /// The CLI and app can open the same directory on first use. Create the
    /// lock target with its final permissions in one operation. Applying
    /// attributes after creation briefly exposes a directory other readers
    /// must reject. Callers still validate the opened descriptor.
    static func createCLIDirectory(_ directory: URL) throws {
        if mkdir(directory.path, 0o700) == 0 || errno == EEXIST { return }
        guard errno == ENOENT else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        try FileManager.default.createDirectory(at: directory.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        guard mkdir(directory.path, 0o700) == 0 || errno == EEXIST else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
    }
}

/// One private document per saved device. The lock also serializes the app and
/// the Mac CLI. Atomic replacement publishes the scan status and history together.
public struct LocalIdentityStore: Sendable {
    public static let shared = Self()
    public static let didChange = Notification.Name("DuoCLIHistoryDidChange")
    let directory: URL
    let catalog: CLICatalogCache

    init(directory: URL? = nil, catalog: CLICatalogCache = .shared) {
        let base = DuoStateDirectory.isTestProcess ? DuoStateDirectory.testProcessScratchRoot : DuoStateDirectory.base
        self.directory = directory ?? base.appending(path: "com.duoupdater.app/CLIIdentity", directoryHint: .isDirectory)
        self.catalog = catalog
    }

    enum Failure: Error { case readOnly, stale, unavailable }

    public struct Verification: Sendable {
        fileprivate let target: CLIHistoryTarget
        fileprivate let id: String
    }

    private struct Document: Codable {
        var version = 2
        var pending: String?
        var verification: String?
        var pinnedScan: String?
        var route: UUID?
        var lastScan: CLIHistory.Scan?
        var current: CLIHistoryGeneration?
        var suspended: [CLIHistoryGeneration] = []

        mutating func authenticate(_ scope: CLIHistoryScope, for target: CLIHistoryTarget) {
            if route != target.route {
                route = target.route
                lastScan = nil
            }
            if current?.scope != scope { activate(scope) }
        }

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
            guard case .remote = target, target.route == route, pending == nil, let previous = suspended.last, let current,
                  previous.scope.account == current.scope.account, previous.scope != current.scope,
                  !previous.active.isEmpty || !previous.closed.isEmpty else { return nil }
            return current.id
        }

        func history(_ target: CLIHistoryTarget, readOnly: Bool = false, revoked: Set<String>? = nil) -> CLIHistory {
            let paused = suspended.reduce(0) { $0 + $1.active.count + $1.closed.count }
            guard route == target.route else {
                return .init(items: [], lastScan: nil, lastSuccess: nil, readOnly: readOnly || !(1...2).contains(version),
                             migration: nil, pausedCount: paused + (current?.active.count ?? 0) + (current?.closed.count ?? 0),
                             associationCount: 0)
            }
            let observed = pending == nil && (lastScan == .complete || lastScan == .partial) ? current?.lastScanID : nil
            var items = current?.active.values.map { $0.item(from: observed, revoked: revoked) } ?? []
            items += current?.closed.map { $0.item(from: nil, revoked: revoked) } ?? []
            items.sort { $0.lastSeen == $1.lastSeen ? $0.id.uuidString < $1.id.uuidString : $0.lastSeen > $1.lastSeen }
            return .init(items: items, lastScan: lastScan, lastSuccess: current?.lastSuccess,
                         readOnly: readOnly || !(1...2).contains(version), migration: migration(target),
                         pausedCount: paused,
                         associationCount: suspended.reduce(current?.associationCount ?? 0) { $0 + $1.associationCount })
        }
    }

    /// The initiation order wins. A later failure, reset or user decision also
    /// invalidates the earlier scan, even across two independent clients.
    func begin(_ target: CLIHistoryTarget, folders: [String]? = nil, purpose: CLIHistoryTicket.Purpose = .inventory,
               now: Date = .now) async throws -> CLIHistoryTicket {
        let grant = target == .local ? folders ?? CLIScanFolders.folders : nil
        return try await access(target, requiring: grant) { doc in
            // Retention is independent of scan success. Hosts that remain
            // offline must not keep expired observations indefinitely.
            doc.prune(at: now)
            let ticket = CLIHistoryTicket(target: target, scanID: CLIIdentityToken.random(), folders: grant, purpose: purpose)
            doc.pending = ticket.scanID
            doc.verification = nil
            doc.pinnedScan = nil
            return ticket
        }
    }

    func prepare(_ ticket: CLIHistoryTicket, scope: CLIHistoryScope) async throws -> CLIHistoryContext {
        try await access(ticket.target, requiring: ticket.folders) { doc in
            guard doc.pending == ticket.scanID,
                  doc.pinnedScan != ticket.scanID || (doc.current?.scope == scope && doc.route == ticket.target.route)
            else { throw Failure.stale }
            doc.authenticate(scope, for: ticket.target)
            guard let context = doc.current?.context(ticket) else { throw Failure.unavailable }
            return context
        }
    }

    @discardableResult
    func commit(_ context: CLIHistoryContext, batch: CLIObservationBatch, now: Date = .now,
                catalogView: CLICatalogView? = nil) async throws -> [String: UUID] {
        try await access(context.ticket.target, requiring: context.ticket.folders,
                         catalogView: batch.linuxCatalog?.view ?? catalogView) { doc in
            guard doc.pending == context.ticket.scanID, doc.current?.id == context.generation,
                  doc.current?.salt == context.request.scopeSalt else { throw Failure.stale }
            doc.pending = nil
            if batch.root == nil {
                // No directory to pin. A previously empty folder may have been
                // removed. Keep the next scan free to discover its first file.
                guard doc.current?.active.isEmpty == true else { throw Failure.stale }
                doc.current?.root = nil
            } else if let current = doc.current, let root = current.root, root != batch.root {
                // The old salt and targeted tokens describe a different directory.
                // Show positive matches in the live list, start fresh on the next scan.
                doc.activate(current.scope)
                doc.lastScan = .partial
                return [:]
            }
            doc.lastScan = batch.complete ? .complete : .partial
            let revoked: Set<String>? = context.ticket.target == .local ? []
                : batch.linuxCatalog?.view.revoked ?? (try? self.catalog.revocations())
            return doc.current?.apply(batch, request: context.request, at: now, revoked: revoked) ?? [:]
        }
    }

    private func closeScan(_ ticket: CLIHistoryTicket, status: CLIHistory.Scan) async throws {
        try await access(ticket.target) { doc in
            guard doc.pending == ticket.scanID else { throw Failure.stale }
            doc.pending = nil
            if ticket.purpose == .inventory { doc.lastScan = status }
        }
    }

    func finish(_ ticket: CLIHistoryTicket) async {
        // Cancellation must retire the reservation too. Re-check its ID
        // under the lock in case a new request has already superseded it.
        await Task { try? await closeScan(ticket, status: .failed) }.value
    }

    func finishLegacy(_ ticket: CLIHistoryTicket) async throws {
        _ = try await whenWritable { try await closeScan(ticket, status: .legacy) }
    }

    /// Read-only queries can continue without local storage. An explicitly
    /// superseded response must never become a successful live inventory.
    func whenWritable<T>(_ operation: () async throws -> T) async throws -> T? {
        do { return try await operation() }
        catch Failure.stale { throw Failure.stale }
        catch is CancellationError { throw CancellationError() }
        catch { return nil }
    }

    /// A package-only query or connection test can verify a peer but cannot
    /// reserve an inventory scan. Order the two before either waits for SSH.
    public func beginVerification(device: UUID, route: UUID? = nil) async -> Verification? {
        let target = CLIHistoryTarget.remote(device, route: route)
        return try? await access(target) { doc in
            guard doc.current != nil || doc.pending != nil else { throw Failure.unavailable }
            let id = CLIIdentityToken.random()
            doc.verification = id
            return Verification(target: target, id: id)
        }
    }

    public func verified(_ security: RemoteLinuxClient.Security, check: Verification) async throws {
        _ = try await whenWritable { try await verified(.linux(security.peer), check: check) }
    }

    func verified(_ scope: CLIHistoryScope, check: Verification) async throws {
        try await access(check.target) { doc in
            guard doc.verification == check.id else { throw Failure.stale }
            doc.verification = nil
            if doc.current?.scope != scope || doc.route != check.target.route { doc.pending = nil }
            // An older, still connecting inventory may finish only for the
            // same authenticated peer. A same-peer package check need not cancel it.
            doc.pinnedScan = doc.pending
            doc.authenticate(scope, for: check.target)
            doc.prune(at: .now)
        }
    }

    public func history(for target: CLIHistoryTarget) async -> CLIHistory {
        do {
            return try await access(target, writing: false) { $0.history(target, revoked: try? catalog.revocations()) }
        } catch {
            return Document().history(target, readOnly: true)
        }
    }

    public func reset(_ target: CLIHistoryTarget) async throws {
        try await access(target) { doc in doc = Document() }
    }

    /// Use the catalog that was sent with the selection, including when
    /// a later result would pause an association the user already saved.
    func associate(_ context: CLIHistoryContext, choice: LinuxObservationRequest, product: CLIProduct,
                   snapshot: LinuxPackageSnapshot, catalog: BundledFingerprintIndex.Catalog) async throws {
        guard let challenge = choice.bindings?.selection, let report = snapshot.observations,
              let root = report.coverage.rootToken,
              let row = report.rows.first(where: { $0.entryToken == challenge.token }),
              let object = row.objectToken else { throw CLIAssociationError.unavailable }
        guard row.observation == .changed, let proof = row.contentToken, let kind = row.linkKind else {
            try await rejectSelection(context, root: root, object: object, catalogView: catalog.view,
                                      reason: row.observation == .matched ? .alreadyIdentified : .unavailable)
        }
        let selection = CLIObservationBatch.Entity(entries: [challenge.token: kind], identity: nil, proof: proof)
        try await associate(context, root: root, object: object, evidence: selection,
                            intent: .init(product: product, salt: challenge.salt, proof: proof), catalogView: catalog.view)
    }

    /// Both successful and refused selections must still describe the same
    /// authorized generation. Neither is an inventory scan.
    private func finishSelection(_ context: CLIHistoryContext, root: String, catalogView: CLICatalogView?,
                                 update: @escaping @Sendable (inout CLIHistoryGeneration) throws -> Void) async throws {
        try await access(context.ticket.target, requiring: context.ticket.folders, catalogView: catalogView) { doc in
            guard doc.pending == context.ticket.scanID, var generation = doc.current,
                  generation.id == context.generation, generation.salt == context.request.scopeSalt,
                  generation.root == nil || generation.root == root else { throw CLIAssociationError.changed }
            try update(&generation)
            doc.current = generation
            doc.pending = nil
        }
    }

    /// Only a stable observation of this object can invalidate its previous
    /// choice. A connection error or a missing name alone cannot do that.
    func rejectSelection(_ context: CLIHistoryContext, root: String, object: String,
                         catalogView: CLICatalogView? = nil, reason: CLIAssociationError) async throws -> Never {
        try await finishSelection(context, root: root, catalogView: catalogView) { generation in
            generation.active[object]?.intent?.pause()
        }
        throw reason
    }

    func associate(_ context: CLIHistoryContext, root: String, object: String,
                   evidence: CLIObservationBatch.Entity, intent: CLIAssociation, now: Date = .now,
                   catalogView: CLICatalogView? = nil) async throws {
        try await finishSelection(context, root: root, catalogView: catalogView) { generation in
            guard evidence.identity == nil else { throw CLIAssociationError.alreadyIdentified }
            guard !evidence.unavailable, !evidence.entries.isEmpty, !intent.paused, evidence.proof == intent.proof
            else { throw CLIAssociationError.unavailable }
            generation.root = root
            generation.associate(object, evidence: evidence, intent: intent, scan: context.ticket.scanID, now: now)
        }
    }

    /// A single action is bound to an instance and its association revision.
    public func removeAssociation(_ target: CLIHistoryTarget, id: UUID) async throws {
        try await removeAssociations(target, id: id)
    }

    /// An explicit device-wide withdrawal also covers paused generations.
    public func removeAllAssociations(_ target: CLIHistoryTarget) async throws {
        try await removeAssociations(target, id: nil)
    }

    private func removeAssociations(_ target: CLIHistoryTarget, id: UUID?) async throws {
        try await access(target) { doc in
            guard doc.route == target.route else { throw Failure.stale }
            var removed = doc.current?.removeAssociations(id) ?? 0
            for index in doc.suspended.indices { removed += doc.suspended[index].removeAssociations(id) }
            guard removed > 0 else { throw Failure.stale }
            doc.suspended.removeAll { $0.active.isEmpty && $0.closed.isEmpty }
            doc.pending = nil
            doc.verification = nil
        }
    }

    public func migrate(device: UUID, route: UUID? = nil, generation: UUID, verified: RemoteLinuxClient.Security) async throws {
        try await migrate(device: device, route: route, generation: generation, peer: verified.peer)
    }

    func migrate(device: UUID, route: UUID? = nil, generation: UUID, peer: LinuxSSHIdentity) async throws {
        let target = CLIHistoryTarget.remote(device, route: route)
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
            doc.verification = nil
            doc.lastScan = nil
        }
    }

    private func file(_ target: CLIHistoryTarget) -> URL {
        switch target {
        case .local: directory.appending(path: "mac-\(getuid()).json")
        case .remote(let id, _): directory.appending(path: "\(id.uuidString).json")
        }
    }

    private func access<T: Sendable>(_ target: CLIHistoryTarget, writing: Bool = true, requiring folders: [String]? = nil,
                                     catalogView: CLICatalogView? = nil,
                                     _ body: @escaping @Sendable (inout Document) throws -> T) async throws -> T {
        let cancelled = OSAllocatedUnfairLock(initialState: false)
        let configured = CLIScanFolders.configuredFolders
        return try await withTaskCancellationHandler {
            try Task.checkCancellation()
            let result = try await offCooperativePool {
                let url = self.file(target)
                try DuoStateDirectory.createCLIDirectory(directory)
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
                guard !writing || (1...2).contains(doc.version) else { throw Failure.readOnly }
                // Version 2 adds optional instance intent. Every v1 record
                // starts unassociated and retains its salts and UUIDs.
                if writing { doc.version = 2 }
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
                func publish() throws {
                    try cancelled.withLock {
                        guard !$0 else { throw CancellationError() }
                        if let folders, folders != (configured ?? CLIScanFolders.folders) { throw Failure.stale }
                        guard rename(temporary.path, url.path) == 0 else { throw Failure.unavailable }
                    }
                }
                // A catalog can change even while a large history is being
                // written. Validate at publication, after the temporary file is durable.
                if let catalogView {
                    guard try self.catalog.withCurrent(catalogView, publish) else { throw Failure.stale }
                } else {
                    try publish()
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
