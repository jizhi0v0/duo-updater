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
    }

    public let items: [Item]
    public let lastScan: Scan?
    public let lastSuccess: Date?
    public let readOnly: Bool
    public let migration: UUID?
    public let pausedCount: Int
}

struct CLIHistoryTicket: Sendable {
    let target: CLIHistoryTarget
    let scanID: String
    var folders: [String]?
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
}

/// The two scanners only supply observations. Absence is an explicit input and
/// is accepted only for requested objects and all of their previous entries.
struct CLIObservationBatch: Sendable {
    struct Entity: Sendable {
        var entries: [String: LinuxObservation.LinkKind]
        var identity: CLIIdentification?
        var unavailable = false
        var content: String?
    }

    var root: String
    var complete: Bool
    var entities: [String: Entity] = [:]
    var missing = Set<String>()
    var checkedEntries = Set<String>()

    init(root: String, complete: Bool) {
        self.root = root
        self.complete = complete
    }

    init(snapshot: LinuxPackageSnapshot, context: CLIHistoryContext) throws {
        guard snapshot.schema == 4, let report = snapshot.observations,
              report.scanID == context.ticket.scanID, let root = report.coverage.rootToken
        else { throw RemoteLinuxError.invalidResponse }
        self.init(root: root, complete: report.coverage.state == .complete)
        for row in report.rows {
            if let entry = row.entryToken { checkedEntries.insert(entry) }
            guard let object = row.objectToken else { continue }
            if row.observation == .missing {
                missing.insert(object)
            } else if let entry = row.entryToken {
                let identity = snapshot.identifications[Data(object.utf8)]
                let unavailable = row.observation != .matched && row.observation != .changed
                let initial = Entity(entries: [:], identity: identity, unavailable: unavailable)
                entities[object, default: initial].entries[entry] = row.linkKind
            }
        }
    }
}

struct CLIHistoryGeneration: Codable {
    struct Instance: Codable {
        var id = UUID()
        var entries: [String: LinuxObservation.LinkKind]
        // A partial scan can confirm a file but miss a launcher. Display only
        // what it saw. Preserve the last full set for the next absence check.
        var partialEntries: [String: LinuxObservation.LinkKind]?
        var targets: Set<String> {
            var result = Set(entries.keys)
            if let partialEntries { result.formUnion(partialEntries.keys) }
            return result
        }
        var identity: CLIIdentification?
        var previous: CLIProduct?
        var content: String?
        var change: CLIHistory.Change?
        var lastSeen: Date
        var scanID: String
        var missingSince: Date?
        var archivedAt: Date?
        var endedAt: Date?

        func item(from observation: String?) -> CLIHistory.Item {
            let entries = partialEntries ?? self.entries
            let life: CLIHistory.Life = if archivedAt != nil { .archived }
                else if endedAt != nil { .ended }
                else if missingSince != nil { .missing }
                else { .observed }
            return .init(id: id, product: identity?.product ?? previous, version: identity?.version,
                         change: change, life: life, lastSeen: lastSeen, missingSince: missingSince,
                         archivedAt: archivedAt, entries: entries.count,
                         hardLinks: entries.values.filter { $0 == .hardLink }.count,
                         launchers: entries.values.filter { $0 == .symlink }.count,
                         confirmed: life == .observed && scanID == observation && identity?.product != nil && change != .unavailable)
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
            // Two individually bounded sets may not fit together. A new
            // complete positive observation can reduce the set again.
            if tokens.count > 4096 { continue }
            let extra = tokens.lazy.filter { !entries.contains($0) }.count
            if objects.count == 4096 || entries.count + extra > 4096 { break }
            objects.append(key)
            entries.formUnion(tokens)
        }
        cursor = UInt(start + objects.count) % rotation
        let request = LinuxObservationRequest(scanID: ticket.scanID, scopeSalt: salt, priorRoot: root,
                                              objects: objects, entries: entries.sorted())
        return CLIHistoryContext(ticket: ticket, generation: id, request: request)
    }

    mutating func apply(_ batch: CLIObservationBatch, request: LinuxObservationRequest,
                        at now: Date) -> [String: UUID] {
        let reliable = batch.complete && (root == nil || root == batch.root)
        if root == nil { root = batch.root }
        if reliable { lastSuccess = now }
        lastScanID = request.scanID
        let tracked = Set(request.objects)
        let targets = Set(request.entries)
        var prior: [String: Instance] = [:]
        for record in active.values where record.missingSince == nil {
            for entry in (record.partialEntries ?? record.entries).keys {
                if let newer = prior[entry], newer.lastSeen > record.lastSeen { continue }
                prior[entry] = record
            }
        }
        var ids: [String: UUID] = [:]
        for (token, observation) in batch.entities {
            var old = active[token]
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
                if observation.unavailable {
                    current.change = .unavailable
                } else if let change {
                    current.change = change
                } else if current.content != observation.content || current.identity?.product != observation.identity?.product
                            || (current.content == nil && current.identity != observation.identity) {
                    current.change = .content
                } else if current.entries != observation.entries && reliable {
                    current.change = current.entries.count == 1 && observation.entries.count == 1 ? .renamed : .links
                } else if current.change == .unavailable {
                    current.change = nil
                }
                if !observation.unavailable {
                    current.content = observation.content
                    current.lastSeen = now
                    current.scanID = request.scanID
                    if reliable { current.entries = observation.entries }
                    current.partialEntries = reliable ? nil : observation.entries
                    current.previous = product ?? current.identity?.product ?? current.previous
                    current.identity = observation.identity
                }
                active[token] = current
                ids[token] = current.id
            } else if let product, !observation.unavailable {
                let record = Instance(entries: observation.entries, identity: observation.identity,
                                      previous: product, content: observation.content, change: change,
                                      lastSeen: now, scanID: request.scanID)
                active[token] = record
                ids[token] = record.id
            }
        }
        if reliable {
            for key in batch.missing where tracked.contains(key) && batch.entities[key] == nil {
                guard var record = active[key], targets.isSuperset(of: record.targets),
                      batch.checkedEntries.isSuperset(of: record.targets) else { continue }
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
            now.timeIntervalSince(record.missingSince ?? record.lastSeen) < 180 * 86400
        }
    }
}
