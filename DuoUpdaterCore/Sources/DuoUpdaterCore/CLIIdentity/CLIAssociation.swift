import Foundation

/// The caller presents localized errors. No rejected input or file proof
/// should ever be included in a diagnostic.
public enum CLIAssociationError: Error, Sendable {
    case invalidName, unavailable, alreadyIdentified, unsupported, changed
}

/// Pins the user's choice while the product picker is visible. There is no
/// bookmark, extra directory grant or persistent path.
public struct CLIFileSelection: Sendable {
    public let name: String
    let path: String
    let stamp: LocalCLIFile

    public init(_ file: URL) throws {
        guard file.isFileURL, let stamp = LocalCLIFile(file.path),
              FxScanner.allowsIdentityScan(file.deletingLastPathComponent().path)
        else { throw CLIAssociationError.unavailable }
        let path = file.deletingLastPathComponent().resolvingSymlinksInPath()
            .appendingPathComponent(file.lastPathComponent, isDirectory: false).path
        guard LocalCLIFile(path) == stamp else { throw CLIAssociationError.changed }
        self.path = path
        self.stamp = stamp
        self.name = file.lastPathComponent
    }
}

extension LocalIdentityStore {
    public func associate(_ choice: CLIFileSelection, with product: CLIProduct) async throws {
        try await associate(choice, with: product, scanner: FxScanner())
    }

    func associate(_ choice: CLIFileSelection, with product: CLIProduct, scanner: FxScanner) async throws {
        let folders = CLIScanFolders.folders
        let grants = MacCLISelection(folders: folders, files: [scanner.conventionalPath.path])
        let ticket = try await begin(.local, folders: folders, purpose: .selection)
        do {
            let context = try await prepare(ticket, scope: grants.scope)
            let salt = CLIIdentityToken.random()
            let (root, object, evidence, catalogView) = try await offCooperativePool {
                let inventory = try grants.snapshot()
                // A provider can inspect a conventional path outside the
                // user's scan folders. That lookup is not a folder grant.
                guard let file = inventory.resolve(choice.path), file.path == choice.path,
                      file.inScanFolder, file.executable, file.stamp == choice.stamp else {
                    throw CLIAssociationError.unavailable
                }
                let url = URL(fileURLWithPath: choice.path)
                let object = file.token(context.request.scopeSalt)
                var request = context.request
                request.objects = [object]
                request.entries = []
                request.bindings = .init(objects: [.init(token: object, salt: salt)])
                let selection = CLIHistoryContext(ticket: ticket, generation: context.generation,
                                                  request: request, folderBoundObjects: [object])
                let catalog = try self.catalog.current()
                let observed = inventory.observations(installs: [], context: selection, catalog: catalog, selectedOnly: true)
                let signed = scanner.checkSignature(url) == .vercel
                guard let root = observed.root, var evidence = observed.entities[object],
                      try inventory == grants.snapshot()
                else { throw CLIAssociationError.changed }
                if signed { evidence.identity = .signature(.fx, version: nil) }
                return (root, object, evidence, catalog)
            }
            guard folders == CLIScanFolders.folders, LocalCLIFile(choice.path) == choice.stamp
            else { throw CLIAssociationError.changed }
            guard evidence.identity == nil, let proof = evidence.proof else {
                try await rejectSelection(context, root: root, object: object, catalogView: catalogView,
                                          reason: evidence.identity == nil ? .unavailable : .alreadyIdentified)
            }
            try await associate(context, root: root, object: object, evidence: evidence,
                                intent: .init(product: product, salt: salt, proof: proof), catalogView: catalogView)
        } catch {
            await finish(ticket)
            if case Failure.stale = error { throw CLIAssociationError.changed }
            throw error
        }
    }
}

struct CLIAssociation: Codable, Sendable {
    var id = UUID()
    let product: CLIProduct
    var salt: String
    var proof: String
    var paused: Bool { salt.isEmpty }

    // A paused or unanswered challenge supplies no evidence of a file edit.
    // Linux omits the binding proof for a match, but its verified public
    // digest can answer the same challenge before we retire this choice.
    func provesEdit(_ observation: CLIObservationBatch.Entity) -> Bool {
        guard !paused else { return false }
        if case .exact(let release) = observation.identity, release.platform == .linux {
            return CLIIdentityToken.digest("duo-bound-v1\0\(salt)\0\(release.sha256)") != proof
        }
        return observation.proof.map { $0 != proof } ?? false
    }

    mutating func pause() {
        salt = ""
        proof = ""
    }
}

extension CLIHistoryGeneration {
    var associationCount: Int {
        active.values.filter { $0.intent != nil }.count + closed.filter { $0.intent != nil }.count
    }

    mutating func associate(_ object: String, evidence: CLIObservationBatch.Entity, intent: CLIAssociation,
                            scan: String, now: Date) {
        var record = Instance(entries: evidence.entries, identity: .associated(intent.product),
                              previous: intent.product, content: evidence.content, lastSeen: now, scanID: scan, intent: intent)
        if var existing = active[object] {
            if existing.missingSince != nil {
                existing.endedAt = now
                closed.append(existing)
                record.change = .rediscovered
            } else {
                record.id = existing.id
                // Selecting one name does not recheck the other launchers.
                let remaining = existing.targets.subtracting(evidence.entries.keys)
                record.unresolvedEntries = remaining.isEmpty ? nil : remaining
            }
        }
        active[object] = record
    }

    mutating func removeAssociations(_ id: UUID?) -> Int {
        func selected(_ record: Instance) -> Bool {
            guard let intent = record.intent else { return false }
            return id == nil || intent.id == id
        }
        let count = active.count + closed.count
        // Exact and native evidence retire the intent when observed. No
        // automatic record is eligible for removal by this operation.
        active = active.filter { !selected($0.value) }
        closed.removeAll(where: selected)
        return count - active.count - closed.count
    }
}
