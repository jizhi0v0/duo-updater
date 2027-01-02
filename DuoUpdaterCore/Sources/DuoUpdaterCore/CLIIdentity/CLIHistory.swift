import Foundation

/// A saved observation is never an installed package or an update authorization.
public enum CLIHistoryTarget: Sendable, Hashable {
    case local
    case remote(UUID, route: UUID? = nil)

    // A saved connection edit hides the old history until SSH authenticates
    // the destination. This value never identifies a host or grants migration.
    var route: UUID? {
        if case .remote(_, let route) = self { return route }
        return nil
    }
}

public struct CLIHistory: Sendable {
    public enum Scan: String, Codable, Sendable { case complete, partial, failed, legacy }
    public enum Life: String, Codable, Sendable { case observed, missing, archived, ended }
    public enum EvidenceIssue: Sendable { case conflict, untrusted }
    public enum Change: String, Codable, Sendable {
        case renamed, links, content, unavailable, replaced, otherProduct, rediscovered
    }

    public struct Item: Identifiable, Sendable {
        public let id: UUID
        public let product: CLIProduct?
        public let version: String?
        public let change: Change?
        public let life: Life
        public let lastSeen: Date
        public let missingSince: Date?
        public let archivedAt: Date?
        public let entries: Int
        public let hardLinks: Int
        public let launchers: Int
        public let confirmed: Bool
        public let issue: EvidenceIssue?
        public let association: CLIProduct?
        public let associationID: UUID?
        public let associationPaused: Bool
    }

    public let items: [Item]
    public let lastScan: Scan?
    public let lastSuccess: Date?
    public let readOnly: Bool
    public let migration: UUID?
    public let pausedCount: Int
    public let associationCount: Int
}

struct CLIHistoryTicket: Sendable {
    enum Purpose: Sendable { case inventory, selection }
    let target: CLIHistoryTarget
    let scanID: String
    var folders: [String]?
    var purpose: Purpose = .inventory
}

struct CLIHistoryScope: Codable, Equatable, Sendable {
    let account: String
    let identity: String

    static func linux(_ peer: LinuxSSHIdentity) -> Self {
        Self(account: CLIIdentityToken.digest("ssh-account\0\(peer.account)"),
             identity: CLIIdentityToken.digest("ssh-host\0\(peer.hostKey)\0userBin"))
    }
}

struct CLIHistoryContext: Sendable {
    let ticket: CLIHistoryTicket
    let generation: UUID
    let request: LinuxObservationRequest
    // Active and paused local choices need a folder grant. Other observations
    // can still use a provider's independent authorization for one file.
    var folderBoundObjects: Set<String> = []
}

/// The two scanners only supply observations. Absence is an explicit input and
/// is accepted only for requested objects and all of their previous entries.
struct CLIObservationBatch: Sendable {
    struct Entity: Sendable {
        var entries: [String: LinuxObservation.LinkKind]
        var identity: CLIIdentification?
        var unavailable = false
        var content: String?
        var proof: String?
    }

    var root: String?
    var complete: Bool
    var entities: [String: Entity] = [:]
    var missing = Set<String>()
    var checkedEntries = Set<String>()
    var linuxCatalog: BundledFingerprintIndex.Catalog?

    init(root: String, complete: Bool) {
        self.root = root
        self.complete = complete
    }

    init(snapshot: LinuxPackageSnapshot, context: CLIHistoryContext, catalog: BundledFingerprintIndex.Catalog) throws {
        guard snapshot.schema == 4, let report = snapshot.observations,
              report.scanID == context.ticket.scanID
        else { throw RemoteLinuxError.invalidResponse }
        linuxCatalog = catalog
        root = report.coverage.rootToken
        complete = report.coverage.state == .complete
        for row in report.rows {
            if let entry = row.entryToken { checkedEntries.insert(entry) }
            guard let object = row.objectToken else { continue }
            if row.observation == .missing {
                missing.insert(object)
            } else if let entry = row.entryToken {
                let identity = snapshot.identifications[Data(object.utf8)]
                let unavailable = row.observation != .matched && row.observation != .changed
                let initial = Entity(entries: [:], identity: identity, unavailable: unavailable, proof: row.contentToken)
                entities[object, default: initial].entries[entry] = row.linkKind
            }
        }
    }
}

struct CLIHistoryGeneration: Codable {
    struct Instance: Codable {
        var id = UUID()
        var entries: [String: LinuxObservation.LinkKind]
        // Show only the latest positive entries. A launcher seen during one
        // partial scan may itself become inaccessible during the next one.
        var partialEntries: [String: LinuxObservation.LinkKind]?
        var unresolvedEntries: Set<String>?
        var identity: CLIIdentification?
        var previous: CLIProduct?
        var content: String?
        // The release stopped matching without evidence of a file edit.
        // Older documents omit this flag. Never retain a confirmed version.
        var unverifiedFingerprint: Bool?
        // A fallback may omit a previously verified Linux release. Preserve
        // its public reference separately from any current identification.
        var unverifiedLinuxRelease: CLIArtifact?
        var change: CLIHistory.Change?
        var lastSeen: Date
        var scanID: String
        var missingSince: Date?
        var archivedAt: Date?
        var endedAt: Date?
        var intent: CLIAssociation?

        var targets: Set<String> {
            var result = Set(entries.keys)
            if let partialEntries { result.formUnion(partialEntries.keys) }
            if let unresolvedEntries { result.formUnion(unresolvedEntries) }
            return result
        }

        mutating func recordEntries(_ latest: [String: LinuxObservation.LinkKind], complete: Bool,
                                    rechecked: Set<String>, replacement: Bool) {
            // The request limit applies to one recheck. Keep new positive
            // entries even when earlier names fill that entire request.
            // Only a complete recheck can retire earlier names.
            var remaining = targets
            if complete { remaining.subtract(rechecked) }
            // A verified replacement establishes a new location immediately.
            // Unrelated partial coverage must not turn it into a later rename.
            if replacement || complete { entries = latest }
            partialEntries = complete ? nil : latest
            remaining.subtract(entries.keys)
            remaining.subtract(latest.keys)
            unresolvedEntries = remaining.isEmpty ? nil : remaining
        }

        func item(from observation: String?, revoked: Set<String>?) -> CLIHistory.Item {
            let entries = partialEntries ?? self.entries
            let life: CLIHistory.Life = if archivedAt != nil { .archived }
                else if endedAt != nil { .ended }
                else if missingSince != nil { .missing }
                else { .observed }
            let issue: CLIHistory.EvidenceIssue?
            switch identity {
            case .exact(let artifact) where revoked?.contains(artifact.sha256) != false: issue = .untrusted
            case nil where unverifiedFingerprint == true: issue = .untrusted
            case .conflict: issue = .conflict
            default: issue = nil
            }
            return .init(id: id, product: identity?.product ?? previous, version: issue == nil ? identity?.version : nil,
                         change: change, life: life, lastSeen: lastSeen, missingSince: missingSince,
                         archivedAt: archivedAt, entries: entries.count,
                         hardLinks: entries.values.filter { $0 == .hardLink }.count,
                         launchers: entries.values.filter { $0 == .symlink }.count,
                         confirmed: life == .observed && scanID == observation && identity?.product != nil
                            && change != .unavailable && intent == nil && issue == nil,
                         issue: issue,
                         association: intent?.product, associationID: intent?.id, associationPaused: intent?.paused == true)
        }
    }

    let scope: CLIHistoryScope
    var id = UUID()
    var salt = CLIIdentityToken.random()
    var root: String?
    var lastSuccess: Date?
    var lastScanID: String?
    var active: [String: Instance] = [:]
    var closed: [Instance] = []
    var cursor: UInt = 0

    mutating func context(_ ticket: CLIHistoryTicket) -> CLIHistoryContext {
        // A selection neither consumes a recheck page nor requests proofs
        // for any earlier choice.
        if ticket.purpose == .selection {
            let request = LinuxObservationRequest(scanID: ticket.scanID, scopeSalt: salt, priorRoot: root)
            return CLIHistoryContext(ticket: ticket, generation: id, request: request)
        }
        let keys = active.keys.sorted()
        // A replacement may leave several generations in the 72-hour window.
        // Rotate the bounded request, never infer the absence of omitted records.
        var objects: [String] = []
        var entries = Set<String>()
        let rotation = UInt(max(keys.count, 1))
        let start = Int(cursor % rotation)
        for i in keys.indices {
            let key = keys[(start + i) % keys.count]
            guard let old = active[key] else { continue }
            let tokens = old.targets
            if tokens.count > 4096 {
                // Prioritize old names when partial sets span more than a
                // request. Only a positive response can reduce this backlog.
                if objects.isEmpty {
                    objects.append(key)
                    entries = Set(tokens.subtracting((old.partialEntries ?? old.entries).keys).sorted().prefix(4096))
                }
                break
            }
            let extra = tokens.lazy.filter { !entries.contains($0) }.count
            if objects.count == 4096 || entries.count + extra > 4096 { break }
            objects.append(key)
            entries.formUnion(tokens)
        }
        cursor = UInt(start + objects.count) % rotation
        var request = LinuxObservationRequest(scanID: ticket.scanID, scopeSalt: salt, priorRoot: root,
                                              objects: objects, entries: entries.sorted())
        let challenges = objects.compactMap { token -> LinuxObservationRequest.Bindings.Challenge? in
            guard let intent = active[token]?.intent, !intent.paused else { return nil }
            return .init(token: token, salt: intent.salt)
        }
        if !challenges.isEmpty { request.bindings = .init(objects: challenges) }
        let choices = ticket.target == .local ? Set(objects.filter { active[$0]?.intent != nil }) : []
        return CLIHistoryContext(ticket: ticket, generation: id, request: request, folderBoundObjects: choices)
    }

    mutating func apply(_ batch: CLIObservationBatch, request: LinuxObservationRequest,
                        at now: Date, revoked: Set<String>? = []) -> [String: UUID] {
        let reliable = batch.complete && (root == nil || root == batch.root)
        if root == nil { root = batch.root }
        if reliable { lastSuccess = now }
        lastScanID = request.scanID
        let tracked = Set(request.objects)
        let rechecked = Set(request.entries).intersection(batch.checkedEntries)
        var prior: [String: Instance] = [:]
        for record in active.values where record.missingSince == nil {
            for entry in (record.partialEntries ?? record.entries).keys {
                if let newer = prior[entry], newer.lastSeen > record.lastSeen { continue }
                prior[entry] = record
            }
        }
        var ids: [String: UUID] = [:]
        for (token, var observation) in batch.entities {
            var old = active[token]
            let previousIntent = old?.intent
            if var intent = previousIntent {
                if observation.identity != nil {
                    // A fresh trusted result takes precedence, even for a
                    // product different from the user's original choice.
                    old?.intent = nil
                } else if !tracked.contains(token) && !observation.unavailable {
                    // Another object's old entry can now point at this file.
                    // The probe returned only that name and had no challenge
                    // for this object. Its own page will verify all its names.
                    continue
                } else if !intent.paused && !observation.unavailable && intent.proof == observation.proof
                            && old?.missingSince == nil {
                    observation.identity = .associated(intent.product)
                } else {
                    // Restoring the original bytes later is not permission
                    // to resume an association that already failed a check.
                    intent.pause()
                    old?.intent = intent
                }
            }
            let product = observation.identity?.product
            let known = old?.identity?.product ?? old?.previous
            let different = product != nil && known != nil && known != product
            var change: CLIHistory.Change?
            // An inaccessible file is not positive evidence of a reinstallation.
            if observation.unavailable && old?.missingSince != nil { continue }
            if var ended = old, ended.missingSince != nil || different {
                ended.endedAt = now
                closed.append(ended)
                active[token] = nil
                old = nil
                change = different ? .otherProduct : .rediscovered
            }
            if let product, !observation.unavailable {
                lastSuccess = now
                // A known copy can replace another copy just as a new file can.
                // Do not count an unchanged entry as another replacement.
                if change == nil, let replaced = observation.entries.keys.sorted().lazy.compactMap({ prior[$0] })
                    .first(where: { $0.id != old?.id }) {
                    change = (replaced.identity?.product ?? replaced.previous) == product ? .replaced : .otherProduct
                }
            }
            if var current = old {
                // Mac observations include a scoped content token. Linux has
                // no such token for automatic matches, but a withdrawn digest
                // also makes an unchanged file stop matching there.
                let sameContent = current.content == observation.content
                // A catalog can contradict or cease to contradict a signature
                // without changing a single byte of the observed Mac file.
                let conflictOnly = current.content != nil && sameContent
                    && (current.identity == .conflict || observation.identity == .conflict)
                let priorLinux: CLIArtifact?
                if case .exact(let artifact) = current.identity, artifact.platform == .linux {
                    priorLinux = artifact
                } else {
                    priorLinux = current.unverifiedLinuxRelease
                }
                let lostFingerprint: Bool
                if observation.identity != nil || !sameContent {
                    lostFingerprint = false
                } else if let priorLinux, let catalog = batch.linuxCatalog {
                    // The probe can report an unmatched file even when its
                    // bytes did not change. Check the index it actually read.
                    lostFingerprint = catalog.store.match(sha256: priorLinux.sha256, platform: .linux,
                                                          architecture: priorLinux.architecture, size: priorLinux.size) == nil
                } else if case .exact(let artifact) = current.identity {
                    lostFingerprint = current.content != nil || revoked?.contains(artifact.sha256) != false
                } else {
                    lostFingerprint = current.unverifiedFingerprint == true
                }
                let restored: Bool
                if let priorLinux, case .exact(let observed) = observation.identity {
                    restored = priorLinux.sha256 == observed.sha256
                } else {
                    restored = current.unverifiedFingerprint == true && current.content != nil && sameContent
                        && product == current.previous && product != nil
                }
                let identityChanged: Bool
                if let previousIntent {
                    identityChanged = previousIntent.provesEdit(observation)
                } else {
                    identityChanged = current.identity?.product != product
                        || (current.content == nil && current.identity != observation.identity)
                        || current.unverifiedLinuxRelease != nil
                }
                if observation.unavailable {
                    current.change = .unavailable
                } else if let change {
                    current.change = change
                } else if !conflictOnly && !lostFingerprint && !restored && (!sameContent || identityChanged) {
                    current.change = .content
                } else if current.entries != observation.entries && reliable {
                    current.change = current.entries.count == 1 && observation.entries.count == 1 ? .renamed : .links
                } else if current.change == .unavailable || (lostFingerprint && current.change == .content) {
                    current.change = nil
                }
                if !observation.unavailable {
                    current.unverifiedFingerprint = lostFingerprint ? true : nil
                    current.unverifiedLinuxRelease = lostFingerprint ? priorLinux : nil
                    current.content = observation.content
                    current.lastSeen = now
                    current.scanID = request.scanID
                    current.recordEntries(observation.entries, complete: reliable,
                                          rechecked: rechecked,
                                          replacement: change == .replaced || change == .otherProduct)
                    current.previous = product ?? current.identity?.product ?? current.previous
                    current.identity = observation.identity
                }
                active[token] = current
                ids[token] = current.id
            } else if !observation.unavailable && (product != nil || observation.identity == .conflict) {
                let record = Instance(entries: observation.entries, identity: observation.identity,
                                      previous: product, content: observation.content, change: change,
                                      lastSeen: now, scanID: request.scanID)
                active[token] = record
                ids[token] = record.id
            }
        }
        if reliable {
            for key in batch.missing where tracked.contains(key) && batch.entities[key] == nil {
                guard var record = active[key] else { continue }
                // The challenged object is gone. Even when a deferred name
                // prevents a missing event, its proof must not be reused.
                record.intent?.pause()
                guard rechecked.isSuperset(of: record.targets) else {
                    active[key] = record
                    continue
                }
                if let since = record.missingSince {
                    if now.timeIntervalSince(since) >= 72 * 3600 {
                        record.archivedAt = now
                        closed.append(record)
                        active[key] = nil
                    }
                } else {
                    record.missingSince = now
                    record.change = nil
                    active[key] = record
                }
            }
        }
        return ids
    }

    mutating func prune(at now: Date) {
        closed.removeAll { record in
            let origin = record.archivedAt ?? record.endedAt ?? record.lastSeen
            return now.timeIntervalSince(origin) >= 90 * 86400
        }
        active = active.filter { _, record in
            record.intent?.paused == false || now.timeIntervalSince(record.missingSince ?? record.lastSeen) < 180 * 86400
        }
    }
}
