import Foundation
import Observation
import DuoUpdaterCore

/// `AppListModel.installing`, and the ownership its ends feed
/// (`InstallOwnership`).
///
/// An install leaves the table once it is done with its row — after it has
/// written that row (`replaceRow`) — and that is when its end is recorded: in
/// the table's own setter, so no write that empties a row can skip it.
struct InstallTable {
    var stages: [String: InstallStage] = [:] {
        didSet {
            let ended = oldValue.keys.filter { stages[$0] == nil }
            if !ended.isEmpty { ownership.record(ended: ended) }
        }
    }
    private(set) var ownership = InstallOwnership()

    /// Run `read`, a scan of the disk that suspends, and say which rows an
    /// install owned at some point while it ran. The mark is taken before the
    /// read and the answer after it: a mark taken late misses an install that
    /// started and finished during the read, whose bundle the read saw before
    /// the swap.
    @MainActor
    static func scan<Scanned>(
        _ table: () -> InstallTable, _ read: () async -> Scanned
    ) async -> (scanned: Scanned, owned: Set<String>) {
        let before = table()
        let mark = before.ownership.mark(installing: before.stages.keys)
        let scanned = await read()
        let after = table()
        return (scanned, after.ownership.owned(since: mark, installing: after.stages.keys))
    }
}

/// The list observes membership. Each active row separately observes its smoothed progress.
@MainActor @Observable
final class InstallRowDisplay {
    fileprivate(set) var stage: InstallStage
    fileprivate(set) var cancel: InstallCancelState?
    fileprivate(set) var cancelPending: Bool

    init(stage: InstallStage, cancel: InstallCancelState?, cancelPending: Bool) {
        self.stage = stage
        self.cancel = cancel
        self.cancelPending = cancelPending
    }
}

@MainActor @Observable
final class InstallRowDisplays {
    private(set) var rows: [String: InstallRowDisplay] = [:]

    func apply(_ output: InstallRowSmoothing<String>.Output) {
        for id in rows.keys where output.stages[id] == nil {
            rows.removeValue(forKey: id)
        }
        for (id, stage) in output.stages {
            let cancel = output.cancels[id]
            let pending = output.cancelPending.contains(id)
            if let row = rows[id] {
                if row.stage != stage { row.stage = stage }
                if row.cancel != cancel { row.cancel = cancel }
                if row.cancelPending != pending { row.cancelPending = pending }
            } else {
                rows[id] = InstallRowDisplay(stage: stage, cancel: cancel, cancelPending: pending)
            }
        }
    }
}

/// A process refusal belongs to one copy and one offer. A scan identifies rows
/// by path, so even a replacement with the very same build needs a new click.
struct NestedInstallRetry: Sendable {
    private var offer: UpdateResult
    private let device: dev_t
    private let inode: ino_t

    init?(_ result: UpdateResult) {
        var info = stat()
        guard result.hasUpdate, result.remote != nil,
              lstat(result.id, &info) == 0, info.st_mode & S_IFMT == S_IFDIR else { return nil }
        offer = result
        device = info.st_dev
        inode = info.st_ino
    }

    private func sameIdentity(_ row: UpdateResult) -> Bool {
        row.id == offer.id && row.app.bundleID == offer.app.bundleID
    }

    /// No disk I/O while rendering the rows. Download URLs can be short-lived,
    /// so compare source and release, and use the freshly checked download.
    func matches(_ row: UpdateResult) -> Bool {
        row.hasUpdate && sameIdentity(row)
            && row.app.versionSide == offer.app.versionSide
            && row.app.vendorBuildVersion == offer.app.vendorBuildVersion
            && row.app.vendorBuildDate == offer.app.vendorBuildDate
            && row.effectiveReleaseChannel == offer.effectiveReleaseChannel
            && row.homebrewSourceIdentifier == offer.homebrewSourceIdentifier
            && row.remote?.sourceName == offer.remote?.sourceName
            && row.remote?.sourceIdentifier == offer.remote?.sourceIdentifier
            && row.remote?.homebrewInstalledCaskVersion == offer.remote?.homebrewInstalledCaskVersion
            && row.remote?.homebrewCaskVersion == offer.remote?.homebrewCaskVersion
            && row.remote?.offeredChannel == offer.remote?.offeredChannel
            && row.remote?.buildNamespace == offer.remote?.buildNamespace
            && row.remote?.versionSide == offer.remote?.versionSide
    }

    /// Refresh the action (including a new major upgrade warning) even if
    /// the bundle was replaced. Only installation requires the original inode.
    func canPublish(_ answer: UpdateResult, over current: [UpdateResult], refreshing: Bool) -> Bool {
        !refreshing && current.contains(where: matches) && sameIdentity(answer)
    }

    /// A refusal can happen after download. Never mint a fresh retry for a
    /// different app that arrived at this path while the install was running.
    func afterRefusal(_ row: UpdateResult) -> Self? {
        guard row.hasUpdate, row.remote != nil, sameIdentity(row), stillOnDisk() else { return nil }
        // An ordinary Update may follow a newer offer during its recheck.
        // Bind to the release that was actually refused, retaining the original inode.
        var refused = self
        refused.offer = row
        return refused
    }

    func stillOnDisk() -> Bool {
        var info = stat()
        return lstat(offer.id, &info) == 0 && info.st_dev == device && info.st_ino == inode
    }

    /// Whether `other` refers to the same on-disk copy and the same offered
    /// release, so a retained UI action cannot rebind to a replacement copy.
    func matches(_ other: Self) -> Bool {
        device == other.device && inode == other.inode && matches(other.offer)
    }
}
